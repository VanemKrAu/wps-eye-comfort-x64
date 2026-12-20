// WPS 12.1.0.26885 x64: native .kuip/.rcc skin switching (no hooks, no registry/kcc writes).
// Works across WPS Writer (wps.exe), Presentation (wpp.exe), and Spreadsheets (et.exe).
namespace skin_switch {

using AppSkinFn = void* (__thiscall*)(void*);
using SwitchTemp2 = void (__thiscall*)(void*, const QString*, const QString*);
using GetStrFn = QString* (__thiscall*)(void*, QString*);
using IsDarkFn = bool (__thiscall*)(void*);
using AddSearchPathFn = void (__thiscall*)(void*, const QString*);
using ApplyFundamentalFn = bool (__thiscall*)(void*, void*, bool, const QString*);
using ResetFundamentalFn = bool (__thiscall*)(void*, void*);
using ClearFundamentalFn = bool (__thiscall*)(void*, void*);

static void refreshOpenDialogs(HMODULE shellDll, void* appSkin, bool toDark) {
    HMODULE qwid = GetModuleHandleW(L"Qt5WidgetsKso.dll");
    if (!qwid || !shellDll || !appSkin) return;
    auto topWidgets = (AllWidgets)GetProcAddress(qwid, "?topLevelWidgets@QApplication@kso_qt@@SA?AV?$QList@PEAVQWidget@kso_qt@@@2@XZ");
    auto updateWid  = (NoArg)GetProcAddress(qwid, "?update@QWidget@kso_qt@@QEAAXXZ");
    auto applyFund  = (ApplyFundamentalFn)GetProcAddress(shellDll, "?applyFundamentalStyleHint@KAppSkin@@QEAA_NPEAVQWidget@kso_qt@@_NAEBVQString@3@@Z");
    auto resetFund  = (ResetFundamentalFn)GetProcAddress(shellDll, "?resetFundamentalStyleHint@KAppSkin@@QEAA_NPEAVQWidget@kso_qt@@@Z");
    auto clearFund  = (ClearFundamentalFn)GetProcAddress(shellDll, "?clearFundamentalStyleHint@KAppSkin@@QEAA_NPEAVQWidget@kso_qt@@@Z");
    if (!topWidgets) return;

    QStringList tops = {nullptr};
    topWidgets(&tops);
    if (tops.d) {
        QString empty = qstr("");
        for (int i = tops.d->begin; i < tops.d->end; i++) {
            void* w = tops.d->array[i];
            if (!w) continue;
            void* dlg = ((CastGet)(*(void***)w)[1])(w, "QDialog");
            if (!dlg) continue;
            if (toDark) {
                if (applyFund) applyFund(appSkin, w, true, &empty);
                if (resetFund) resetFund(appSkin, w);
            } else {
                if (clearFund) clearFund(appSkin, w);
                if (resetFund) resetFund(appSkin, w);
            }
            if (updateWid) updateWid(w);
        }
        api.destroy(&empty);
        blue::releaseWidgets(tops);
    }
}

static bool readablePtr(const void* p, size_t n) {
    if (!p) return false;
    MEMORY_BASIC_INFORMATION mbi;
    if (!VirtualQuery(p, &mbi, sizeof(mbi))) return false;
    if (mbi.State != MEM_COMMIT) return false;
    if (mbi.Protect & (PAGE_NOACCESS | PAGE_GUARD)) return false;
    uintptr_t start = (uintptr_t)p;
    uintptr_t end = start + n;
    if (end < start) return false;
    if (end > (uintptr_t)mbi.BaseAddress + mbi.RegionSize) return false;
    return true;
}

static bool apply(Request* req) {
    HMODULE promeDll = GetModuleHandleW(L"kprometheus.dll");
    HMODULE shellDll = GetModuleHandleW(L"kshell.dll");
    HMODULE liteDll  = GetModuleHandleW(L"ksolite.dll");
    void* app = api.instance();
    if (!app || !promeDll || !shellDll) {
        req->status = -81;
        return false;
    }

    void* promeSkin = api.skin ? api.skin(app) : nullptr;
    auto getAppSkin = (AppSkinFn)GetProcAddress(shellDll, "?skin@KApplication@@QEAAPEAVKAppSkin@@XZ");
    void* appSkinCand = nullptr;
    if (getAppSkin && readablePtr((char*)app + 0x2c8, 8)) {
        void* appHolder = *(void**)((char*)app + 0x2c8);
        if (readablePtr(appHolder, 8)) {
            appSkinCand = getAppSkin(app);
        }
    }
    void* vtKAppSkin = (void*)GetProcAddress(shellDll, "??_7KAppSkin@@6B@");
    bool appSkinOk = readablePtr(appSkinCand, 8) && (!vtKAppSkin || *(void**)appSkinCand == vtKAppSkin);
    void* appSkin = appSkinOk ? appSkinCand : nullptr;
    if (!promeSkin && !appSkin) {
        req->status = -82;
        return false;
    }

    // Optional switch command in record 0: kind="switch", name=skinName, value=searchDir (may be empty)
    bool doSwitch = false;
    const char* targetName = nullptr;
    const char* searchDir = "";
    for (DWORD i = 0; i < req->count; i++) {
        if (!strcmp(req->records[i].kind, "switch")) {
            doSwitch = true;
            targetName = req->records[i].name;
            searchDir = req->records[i].value;
            break;
        }
    }

    if (doSwitch) {
        if (!targetName || !targetName[0]) {
            req->status = -83;
            return false;
        }
        QString qName = qstr(targetName);
        QString qDir  = qstr(searchDir);

        void* promeInner = promeSkin ? *(void**)((char*)promeSkin + 0x18) : nullptr;
        void* appInner   = appSkin ? *(void**)((char*)appSkin + 0x40) : nullptr;
        auto removeGlobalSync = liteDll ? (NoArg)GetProcAddress(liteDll, "?removeGlobalSkinChangeSupport@KSkin@@QEAAXXZ") : nullptr;
        auto addGlobalSync    = liteDll ? (NoArg)GetProcAddress(liteDll, "?addGlobalSkinChangeSupport@KSkin@@QEAAXXZ") : nullptr;

        // Disable WPS's cross-process skin sync broadcast before switching so switching WPP/ET
        // never triggers an IPC reload of "2018white" in already-dark WPS Writer/PPT processes!
        if (removeGlobalSync) {
            if (promeInner) removeGlobalSync(promeInner);
            if (appInner)   removeGlobalSync(appInner);
        }

        // Register custom skin search path in KPromeSkin's inner KSkin when switching to a custom dir.
        if (searchDir[0] && liteDll) {
            auto addSearch = (AddSearchPathFn)GetProcAddress(liteDll, "?addSearchPath@KLiteSkin@@IEAAXAEBVQString@kso_qt@@@Z");
            if (addSearch && promeInner) {
                addSearch(promeInner, &qDir);
            }
        }

        // Switch KPromeSkin with bSave=false, bAll=false, bForce=true (zero kcc/registry mutation).
        if (api.switchSkin && promeSkin) {
            api.switchSkin(promeSkin, &qName, false, false, true);
        }

        // Switch KAppSkin temporarily (ribbon, toolbar, statusbar, popups) with zero persistence.
        auto swTemp = (SwitchTemp2)GetProcAddress(shellDll, "?switchTempSkin@KAppSkin@@QEAAXAEBVQString@kso_qt@@0@Z");
        if (swTemp && appSkin) {
            swTemp(appSkin, &qName, &qDir);
        }

        auto updateUi = (NoArg)GetProcAddress(shellDll, "?updateUiColor@KApplication@@QEAAXXZ");
        if (updateUi && appSkin) {
            updateUi(app);
        }

        // Synchronize already-open QDialogs (Find/Replace, Format Cells, Page Setup, etc.)
        // with WPS's native KFundamentalDialog engine on both dark switch and light restore.
        if (appSkin) refreshOpenDialogs(shellDll, appSkin, searchDir[0] != 0);

        // When restoring back to built-in skin (searchDir empty), re-enable WPS's native sync cleanly.
        if (!searchDir[0] && addGlobalSync) {
            if (promeInner) addGlobalSync(promeInner);
            if (appInner)   addGlobalSync(appInner);
        }

        api.destroy(&qDir);
        api.destroy(&qName);
    }

    // Read back live state into records where kind=="query" or kind=="switch"
    char promeCur[96] = {0};
    char appCur[96] = {0};
    int promeIsDark = -1;
    int appIsDark = -1;

    auto getPromeName = (GetStrFn)GetProcAddress(promeDll, "?getSkinName@KPromeSkin@@QEBA?AVQString@kso_qt@@XZ");
    auto isPromeDark  = (IsDarkFn)GetProcAddress(promeDll, "?isDarkSkin@KPromeSkin@@QEBA_NXZ");
    if (promeSkin && getPromeName) {
        QString out = {nullptr};
        getPromeName(promeSkin, &out);
        if (out.d) {
            textOf(out, promeCur, sizeof(promeCur));
            api.destroy(&out);
        }
    }
    if (promeSkin && isPromeDark) {
        promeIsDark = isPromeDark(promeSkin) ? 1 : 0;
    }

    auto getAppCur = (GetStrFn)GetProcAddress(shellDll, "?getCurSkinName@KAppSkin@@QEBA?AVQString@kso_qt@@XZ");
    auto isAppDark = (IsDarkFn)GetProcAddress(shellDll, "?isDarkSkin@KAppSkin@@QEAA_NXZ");
    if (appSkin && getAppCur) {
        QString out = {nullptr};
        getAppCur(appSkin, &out);
        if (out.d) {
            textOf(out, appCur, sizeof(appCur));
            api.destroy(&out);
        }
    }
    if (appSkin && isAppDark) {
        appIsDark = isAppDark(appSkin) ? 1 : 0;
    }
    if (!promeCur[0] && appCur[0]) {
        strncpy(promeCur, appCur, sizeof(promeCur) - 1);
        promeCur[sizeof(promeCur) - 1] = 0;
    }
    if (!appCur[0] && promeCur[0]) {
        strncpy(appCur, promeCur, sizeof(appCur) - 1);
        appCur[sizeof(appCur) - 1] = 0;
    }
    if (promeIsDark < 0 && appIsDark >= 0) promeIsDark = appIsDark;
    if (appIsDark < 0) appIsDark = promeIsDark;

    // Populate output records (up to req->count)
    for (DWORD i = 0; i < req->count; i++) {
        auto& r = req->records[i];
        if (!strcmp(r.kind, "switch") || !strcmp(r.kind, "query")) {
            if (!strcmp(r.style, "prome")) {
                strncpy(r.name, promeCur, sizeof(r.name) - 1);
                r.name[sizeof(r.name) - 1] = 0;
                wsprintfA(r.value, "%d", promeIsDark);
            } else if (!strcmp(r.style, "app")) {
                strncpy(r.name, appCur, sizeof(r.name) - 1);
                r.name[sizeof(r.name) - 1] = 0;
                wsprintfA(r.value, "%d", appIsDark);
            } else {
                // Default summary record: style="state", name=promeCur, value="appCur|promeDark|appDark"
                strncpy(r.name, promeCur, sizeof(r.name) - 1);
                r.name[sizeof(r.name) - 1] = 0;
                wsprintfA(r.value, "%s|%d|%d", appCur, promeIsDark, appIsDark);
            }
        }
    }

    if (doSwitch && targetName) {
        if (strcmp(promeCur, targetName) != 0 || (appSkin && strcmp(appCur, targetName) != 0)) {
            req->status = -84;
            return false;
        }
    }
    return true;
}

} // namespace skin_switch
