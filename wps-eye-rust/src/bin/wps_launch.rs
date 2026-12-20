#![windows_subsystem = "windows"]

use std::ffi::{c_void, OsStr, OsString};
use std::mem::{size_of, zeroed};
use std::os::windows::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use std::ptr::{null, null_mut};

type Handle = *mut c_void;
type Bool = i32;

const CONTROLLER_EXE_NAME: &str = "WPS-Eye-Comfort-Rust.exe";
const CONTROLLER_EXE_ALT_NAME: &str = "wps-eye-comfort.exe";
const CONTROLLER_ARGS: &str = " --minimized --auto-start";
const CONTROLLER_MUTEX_NAME: &str = "Local\\WpsEyeComfortRustV4";
const SYNCHRONIZE: u32 = 0x0010_0000;
const ERROR_ACCESS_DENIED: u32 = 5;
const DETACHED_PROCESS: u32 = 0x0000_0008;
const CREATE_NEW_PROCESS_GROUP: u32 = 0x0000_0200;
const CREATE_SUSPENDED: u32 = 0x00000004;
const STARTF_USESHOWWINDOW: u32 = 0x0000_0001;
const SW_HIDE: u16 = 0;
const PAGE_EXECUTE_READWRITE: u32 = 0x00000040;
const PROCESS_BASIC_INFORMATION_CLASS: u32 = 0;
const PEB_IMAGE_BASE_OFFSET: usize = 0x10;
const TARGET_RVA: usize = 0x46780;
const TARGET_HEAD: [u8; 16] = [
    0x40, 0x53, 0x48, 0x83, 0xEC, 0x30, 0x48, 0x8B, 0x01, 0x48, 0x8B, 0xD9, 0xFF, 0x10, 0x85, 0xC0,
];
const PATCH_BYTES: [u8; 3] = [0x31, 0xC0, 0xC3];

const HKEY_CURRENT_USER_RAW: usize = 0x8000_0001;
const HKEY_LOCAL_MACHINE_RAW: usize = 0x8000_0002;
const KEY_READ: u32 = 0x20019;
const KEY_WOW64_64KEY: u32 = 0x0100;
const REG_SZ: u32 = 1;
const REG_EXPAND_SZ: u32 = 2;

#[repr(C)]
struct StartupInfoW {
    cb: u32,
    lp_reserved: *mut u16,
    lp_desktop: *mut u16,
    lp_title: *mut u16,
    dw_x: u32,
    dw_y: u32,
    dw_x_size: u32,
    dw_y_size: u32,
    dw_x_count_chars: u32,
    dw_y_count_chars: u32,
    dw_fill_attribute: u32,
    dw_flags: u32,
    w_show_window: u16,
    cb_reserved2: u16,
    lp_reserved2: *mut u8,
    h_std_input: Handle,
    h_std_output: Handle,
    h_std_error: Handle,
}

#[repr(C)]
struct ProcessInformation {
    h_process: Handle,
    h_thread: Handle,
    dw_process_id: u32,
    dw_thread_id: u32,
}

#[repr(C)]
struct ProcessBasicInformation {
    exit_status: i32,
    _pad0: u32,
    peb_base_address: *mut c_void,
    affinity_mask: usize,
    base_priority: i32,
    _pad1: i32,
    unique_process_id: usize,
    inherited_from_unique_process_id: usize,
}

#[link(name = "kernel32")]
extern "system" {
    fn CreateProcessW(
        lp_application_name: *const u16,
        lp_command_line: *mut u16,
        lp_process_attributes: *mut c_void,
        lp_thread_attributes: *mut c_void,
        b_inherit_handles: Bool,
        dw_creation_flags: u32,
        lp_environment: *mut c_void,
        lp_current_directory: *const u16,
        lp_startup_info: *mut StartupInfoW,
        lp_process_information: *mut ProcessInformation,
    ) -> Bool;
    fn ResumeThread(h_thread: Handle) -> u32;
    fn CloseHandle(h_object: Handle) -> Bool;
    fn ReadProcessMemory(
        h_process: Handle,
        lp_base_address: *const c_void,
        lp_buffer: *mut c_void,
        n_size: usize,
        lp_number_of_bytes_read: *mut usize,
    ) -> Bool;
    fn WriteProcessMemory(
        h_process: Handle,
        lp_base_address: *mut c_void,
        lp_buffer: *const c_void,
        n_size: usize,
        lp_number_of_bytes_written: *mut usize,
    ) -> Bool;
    fn VirtualProtectEx(
        h_process: Handle,
        lp_address: *mut c_void,
        dw_size: usize,
        fl_new_protect: u32,
        lpfl_old_protect: *mut u32,
    ) -> Bool;
    fn FlushInstructionCache(h_process: Handle, lp_base_address: *const c_void, dw_size: usize) -> Bool;
    fn OpenMutexW(
        dw_desired_access: u32,
        b_inherit_handle: Bool,
        lp_name: *const u16,
    ) -> Handle;
    fn GetLastError() -> u32;
}

#[link(name = "advapi32")]
extern "system" {
    fn RegOpenKeyExW(
        h_key: Handle,
        lp_sub_key: *const u16,
        ul_options: u32,
        sam_desired: u32,
        phk_result: *mut Handle,
    ) -> i32;
    fn RegQueryValueExW(
        h_key: Handle,
        lp_value_name: *const u16,
        lp_reserved: *mut u32,
        lp_type: *mut u32,
        lp_data: *mut u8,
        lpcb_data: *mut u32,
    ) -> i32;
    fn RegCloseKey(h_key: Handle) -> i32;
}

#[link(name = "ntdll")]
extern "system" {
    fn NtQueryInformationProcess(
        process_handle: Handle,
        process_information_class: u32,
        process_information: *mut c_void,
        process_information_length: u32,
        return_length: *mut u32,
    ) -> i32;
}

fn wide_null(s: &OsStr) -> Vec<u16> {
    s.encode_wide().chain(std::iter::once(0)).collect()
}

fn expand_env_vars(input: &str) -> String {
    let chars: Vec<char> = input.chars().collect();
    let mut out = String::with_capacity(input.len());
    let mut i = 0usize;
    while i < chars.len() {
        if chars[i] == '%' && i + 1 < chars.len() {
            if let Some(rel) = chars[i + 1..].iter().position(|&c| c == '%') {
                let end = i + 1 + rel;
                let name: String = chars[i + 1..end].iter().collect();
                if !name.is_empty() {
                    if let Some(val) = std::env::var_os(&name) {
                        out.push_str(&val.to_string_lossy());
                        i = end + 1;
                        continue;
                    }
                }
            }
        }
        out.push(chars[i]);
        i += 1;
    }
    out
}

fn read_reg_string(root: usize, subkey: &str, value_name: &str) -> Option<String> {
    let sub = wide_null(OsStr::new(subkey));
    let mut hkey: Handle = null_mut();
    let rc = unsafe {
        RegOpenKeyExW(
            root as Handle,
            sub.as_ptr(),
            0,
            KEY_READ | KEY_WOW64_64KEY,
            &mut hkey,
        )
    };
    if rc != 0 || hkey.is_null() {
        return None;
    }
    let name = wide_null(OsStr::new(value_name));
    let mut ty = 0u32;
    let mut cb = 0u32;
    let rc = unsafe {
        RegQueryValueExW(hkey, name.as_ptr(), null_mut(), &mut ty, null_mut(), &mut cb)
    };
    if rc != 0 || cb < 2 || (ty != REG_SZ && ty != REG_EXPAND_SZ) {
        unsafe {
            RegCloseKey(hkey);
        }
        return None;
    }
    let mut buf = vec![0u8; cb as usize];
    let mut cb2 = cb;
    let rc = unsafe {
        RegQueryValueExW(
            hkey,
            name.as_ptr(),
            null_mut(),
            &mut ty,
            buf.as_mut_ptr(),
            &mut cb2,
        )
    };
    unsafe {
        RegCloseKey(hkey);
    }
    if rc != 0 {
        return None;
    }
    let used = (cb2 as usize).min(buf.len());
    let units: Vec<u16> = buf[..used]
        .chunks_exact(2)
        .map(|c| u16::from_le_bytes([c[0], c[1]]))
        .collect();
    let len = units.iter().position(|&c| c == 0).unwrap_or(units.len());
    let text = String::from_utf16_lossy(&units[..len]);
    if ty == REG_EXPAND_SZ {
        Some(expand_env_vars(&text))
    } else {
        Some(text)
    }
}

fn is_launcher_name(path: &Path) -> bool {
    match path.file_name().and_then(|n| n.to_str()) {
        Some(name) => {
            name.eq_ignore_ascii_case("wps-launch.exe")
                || name.eq_ignore_ascii_case(CONTROLLER_EXE_ALT_NAME)
                || name.eq_ignore_ascii_case(CONTROLLER_EXE_NAME)
        }
        None => false,
    }
}

fn is_same_as_current_exe(path: &Path) -> bool {
    let Ok(current) = std::env::current_exe() else {
        return false;
    };
    match (std::fs::canonicalize(path), std::fs::canonicalize(&current)) {
        (Ok(a), Ok(b)) => a == b,
        _ => path == current,
    }
}

fn is_valid_wps_candidate(path: &Path) -> bool {
    let Some(name) = path.file_name().and_then(|n| n.to_str()) else {
        return false;
    };
    if !name.eq_ignore_ascii_case("wps.exe") {
        return false;
    }
    if is_launcher_name(path) || is_same_as_current_exe(path) {
        return false;
    }
    path.is_file()
}

fn find_wps_in_root(root: &Path) -> Option<PathBuf> {
    if is_valid_wps_candidate(root) {
        return Some(root.to_path_buf());
    }
    let direct = [root.join("office6").join("wps.exe"), root.join("wps.exe")];
    for cand in &direct {
        if is_valid_wps_candidate(cand) {
            return Some(cand.clone());
        }
    }
    let entries = std::fs::read_dir(root).ok()?;
    let mut subdirs: Vec<PathBuf> = entries
        .filter_map(|e| e.ok().map(|e| e.path()))
        .filter(|p| p.is_dir())
        .collect();
    subdirs.sort_by(|a, b| b.file_name().cmp(&a.file_name()));
    for dir in subdirs {
        for cand in [dir.join("office6").join("wps.exe"), dir.join("wps.exe")] {
            if is_valid_wps_candidate(&cand) {
                return Some(cand);
            }
        }
    }
    None
}

fn command_exe_path(command: &str) -> Option<PathBuf> {
    let trimmed = command.trim();
    if trimmed.is_empty() {
        return None;
    }
    let raw = if let Some(rest) = trimmed.strip_prefix('"') {
        match rest.find('"') {
            Some(end) => &rest[..end],
            None => rest,
        }
    } else {
        trimmed.split_whitespace().next().unwrap_or("")
    };
    let expanded = expand_env_vars(raw);
    if expanded.trim().is_empty() {
        return None;
    }
    Some(PathBuf::from(expanded))
}

fn resolve_wps_from_command(command: &str) -> Option<PathBuf> {
    let exe = command_exe_path(command)?;
    if is_launcher_name(&exe) || is_same_as_current_exe(&exe) {
        return None;
    }
    if is_valid_wps_candidate(&exe) {
        return Some(exe);
    }
    let parent = exe.parent()?;
    if let Some(found) = find_wps_in_root(parent) {
        return Some(found);
    }
    parent.parent().and_then(find_wps_in_root)
}

fn resolve_wps_from_install_root(value: &str) -> Option<PathBuf> {
    let cleaned = expand_env_vars(value.trim().trim_matches('"'));
    if cleaned.is_empty() {
        return None;
    }
    let path = PathBuf::from(cleaned);
    if is_valid_wps_candidate(&path) {
        return Some(path);
    }
    if let Some(found) = find_wps_in_root(&path) {
        return Some(found);
    }
    path.parent().and_then(find_wps_in_root)
}

fn find_wps_exe() -> Option<PathBuf> {
    if let Some(raw) = std::env::var_os("WPS_EXE_PATH") {
        let text = raw.to_string_lossy();
        let expanded = expand_env_vars(&text);
        let direct = PathBuf::from(expanded.trim().trim_matches('"'));
        if is_valid_wps_candidate(&direct) {
            return Some(direct);
        }
        if let Some(found) = resolve_wps_from_install_root(&text) {
            return Some(found);
        }
    }

    for root in [HKEY_CURRENT_USER_RAW, HKEY_LOCAL_MACHINE_RAW] {
        if let Some(command) =
            read_reg_string(root, r"Software\Classes\Word.Document.12\shell\open\command", "")
        {
            if let Some(found) = resolve_wps_from_command(&command) {
                return Some(found);
            }
        }
    }

    let install_root_keys = [
        (
            HKEY_CURRENT_USER_RAW,
            r"Software\Kingsoft\Office\6.0\Common\InstallRoot",
        ),
        (
            HKEY_LOCAL_MACHINE_RAW,
            r"SOFTWARE\Kingsoft\Office\6.0\Common\InstallRoot",
        ),
        (
            HKEY_LOCAL_MACHINE_RAW,
            r"SOFTWARE\WOW6432Node\Kingsoft\Office\6.0\Common\InstallRoot",
        ),
    ];
    for (root, key) in install_root_keys {
        for value_name in ["Path", ""] {
            if let Some(value) = read_reg_string(root, key, value_name) {
                if let Some(found) = resolve_wps_from_install_root(&value) {
                    return Some(found);
                }
            }
        }
    }

    let app_path_keys = [
        (
            HKEY_CURRENT_USER_RAW,
            r"Software\Microsoft\Windows\CurrentVersion\App Paths\wps.exe",
        ),
        (
            HKEY_LOCAL_MACHINE_RAW,
            r"SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\wps.exe",
        ),
        (
            HKEY_LOCAL_MACHINE_RAW,
            r"SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\App Paths\wps.exe",
        ),
    ];
    for (root, key) in app_path_keys {
        if let Some(value) = read_reg_string(root, key, "") {
            let cleaned = expand_env_vars(value.trim().trim_matches('"'));
            let cand = PathBuf::from(cleaned);
            if is_valid_wps_candidate(&cand) {
                return Some(cand);
            }
        }
    }

    let fallback_roots = [
        r"C:\Program Files\WPS Office",
        r"C:\Program Files (x86)\WPS Office",
        r"D:\WPS Office",
        r"D:\Program Files\WPS Office",
        r"E:\Program Files\WPS Office",
    ];
    for root in fallback_roots {
        if let Some(found) = find_wps_in_root(Path::new(root)) {
            return Some(found);
        }
    }
    None
}

fn find_controller_exe() -> Option<PathBuf> {
    let current = std::env::current_exe().ok()?;
    let exe_dir = current.parent()?;
    let mut candidates = vec![
        exe_dir.join(CONTROLLER_EXE_NAME),
        exe_dir.join(CONTROLLER_EXE_ALT_NAME),
    ];
    let mut ancestor = exe_dir;
    for _ in 0..3 {
        let Some(parent) = ancestor.parent() else {
            break;
        };
        ancestor = parent;
        candidates.push(ancestor.join(CONTROLLER_EXE_NAME));
    }
    candidates
        .into_iter()
        .find(|p| p.is_file() && p.as_path() != current.as_path())
}

fn push_quoted_arg(cmd: &mut Vec<u16>, arg: &OsString) {
    let units: Vec<u16> = arg.encode_wide().collect();
    let needs_quote = units.is_empty()
        || units.iter().any(|&c| c == b' ' as u16 || c == b'\t' as u16 || c == b'"' as u16);
    if !needs_quote {
        cmd.extend_from_slice(&units);
        return;
    }
    cmd.push(b'"' as u16);
    let mut backslashes = 0usize;
    for &c in &units {
        if c == b'\\' as u16 {
            backslashes += 1;
        } else if c == b'"' as u16 {
            for _ in 0..(backslashes * 2 + 1) {
                cmd.push(b'\\' as u16);
            }
            cmd.push(b'"' as u16);
            backslashes = 0;
        } else {
            for _ in 0..backslashes {
                cmd.push(b'\\' as u16);
            }
            backslashes = 0;
            cmd.push(c);
        }
    }
    for _ in 0..(backslashes * 2) {
        cmd.push(b'\\' as u16);
    }
    cmd.push(b'"' as u16);
}

fn normalize_mode(arg: &OsStr) -> Option<&'static str> {
    let s = arg.to_string_lossy();
    match s.to_ascii_lowercase().as_str() {
        "/wps" | "-wps" => Some("/wps"),
        "/et" | "-et" => Some("/et"),
        "/wpp" | "-wpp" => Some("/wpp"),
        "/pdf" | "-pdf" => Some("/pdf"),
        "/ofd" | "-ofd" => Some("/ofd"),
        _ => None,
    }
}

fn infer_mode_from_file(arg: &OsStr) -> Option<&'static str> {
    let s = arg.to_string_lossy().to_ascii_lowercase();
    let path = s.split('?').next().unwrap_or(s.as_str());
    let path = path.trim_matches('"');
    if path.ends_with(".pdf") || path.ends_with(".fdf") {
        Some("/pdf")
    } else if path.ends_with(".ofd") || path.ends_with(".opg") {
        Some("/ofd")
    } else if path.ends_with(".xls")
        || path.ends_with(".xlsx")
        || path.ends_with(".xlsm")
        || path.ends_with(".xlsb")
        || path.ends_with(".et")
        || path.ends_with(".ett")
        || path.ends_with(".csv")
        || path.ends_with(".ods")
    {
        Some("/et")
    } else if path.ends_with(".ppt")
        || path.ends_with(".pptx")
        || path.ends_with(".pptm")
        || path.ends_with(".pps")
        || path.ends_with(".ppsx")
        || path.ends_with(".dps")
        || path.ends_with(".dpt")
        || path.ends_with(".odp")
    {
        Some("/wpp")
    } else {
        None
    }
}

fn patch_suspended_process(process: Handle) {
    let mut pbi: ProcessBasicInformation = unsafe { zeroed() };
    let mut ret_len = 0u32;
    let status = unsafe {
        NtQueryInformationProcess(
            process,
            PROCESS_BASIC_INFORMATION_CLASS,
            &mut pbi as *mut _ as *mut c_void,
            size_of::<ProcessBasicInformation>() as u32,
            &mut ret_len,
        )
    };
    if status != 0 || pbi.peb_base_address.is_null() {
        return;
    }

    let mut image_base: usize = 0;
    let mut read = 0usize;
    let image_base_ptr = unsafe { (pbi.peb_base_address as *const u8).add(PEB_IMAGE_BASE_OFFSET) };
    let ok = unsafe {
        ReadProcessMemory(
            process,
            image_base_ptr as *const c_void,
            &mut image_base as *mut _ as *mut c_void,
            size_of::<usize>(),
            &mut read,
        )
    };
    if ok == 0 || read != size_of::<usize>() || image_base == 0 {
        return;
    }

    let target = (image_base + TARGET_RVA) as *mut c_void;
    let mut head = [0u8; 16];
    let mut read = 0usize;
    let ok = unsafe {
        ReadProcessMemory(
            process,
            target,
            head.as_mut_ptr() as *mut c_void,
            head.len(),
            &mut read,
        )
    };
    if ok == 0 || read != head.len() || head != TARGET_HEAD {
        return;
    }

    let mut old_protect = 0u32;
    let ok = unsafe {
        VirtualProtectEx(
            process,
            target,
            PATCH_BYTES.len(),
            PAGE_EXECUTE_READWRITE,
            &mut old_protect,
        )
    };
    if ok == 0 {
        return;
    }

    let mut written = 0usize;
    let wrote = unsafe {
        WriteProcessMemory(
            process,
            target,
            PATCH_BYTES.as_ptr() as *const c_void,
            PATCH_BYTES.len(),
            &mut written,
        )
    };

    let mut restored = 0u32;
    unsafe {
        VirtualProtectEx(
            process,
            target,
            PATCH_BYTES.len(),
            old_protect,
            &mut restored,
        );
    }

    if wrote != 0 && written == PATCH_BYTES.len() {
        unsafe {
            FlushInstructionCache(process, target, PATCH_BYTES.len());
        }
    }
}

fn ensure_controller_running() {
    let mutex_name: Vec<u16> = CONTROLLER_MUTEX_NAME
        .encode_utf16()
        .chain(std::iter::once(0))
        .collect();
    let existing = unsafe { OpenMutexW(SYNCHRONIZE, 0, mutex_name.as_ptr()) };
    if !existing.is_null() {
        unsafe {
            CloseHandle(existing);
        }
        return;
    }
    if unsafe { GetLastError() } == ERROR_ACCESS_DENIED {
        return;
    }

    let Some(controller_path) = find_controller_exe() else {
        return;
    };
    let exe_path = controller_path.as_os_str();
    let exe_wide = wide_null(exe_path);
    let mut cmdline: Vec<u16> = Vec::with_capacity(128);
    cmdline.push(b'"' as u16);
    cmdline.extend(exe_path.encode_wide());
    cmdline.push(b'"' as u16);
    cmdline.extend(CONTROLLER_ARGS.encode_utf16());
    cmdline.push(0);

    let cur_dir: Option<Vec<u16>> = controller_path
        .parent()
        .map(|p| wide_null(p.as_os_str()));

    let mut si: StartupInfoW = unsafe { zeroed() };
    si.cb = size_of::<StartupInfoW>() as u32;
    si.dw_flags = STARTF_USESHOWWINDOW;
    si.w_show_window = SW_HIDE;
    let mut pi: ProcessInformation = unsafe { zeroed() };
    let ok = unsafe {
        CreateProcessW(
            exe_wide.as_ptr(),
            cmdline.as_mut_ptr(),
            null_mut(),
            null_mut(),
            0,
            DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP,
            null_mut(),
            cur_dir.as_ref().map_or(null(), |p| p.as_ptr()),
            &mut si,
            &mut pi,
        )
    };
    if ok != 0 {
        unsafe {
            CloseHandle(pi.h_thread);
            CloseHandle(pi.h_process);
        }
    }
}

fn run() -> i32 {
    let mut mode = "/wps";
    let mut passthrough: Vec<OsString> = Vec::new();
    let mut mode_found = false;
    for arg in std::env::args_os().skip(1) {
        if !mode_found {
            if let Some(canon) = normalize_mode(&arg) {
                mode = canon;
                mode_found = true;
                continue;
            }
        }
        passthrough.push(arg);
    }
    if !mode_found {
        for arg in &passthrough {
            if let Some(inferred) = infer_mode_from_file(arg) {
                mode = inferred;
                break;
            }
        }
    }

    let Some(wps_path) = find_wps_exe() else {
        return 2;
    };
    let exe_path = wps_path.as_os_str();
    let exe_wide = wide_null(exe_path);
    let mut cmdline: Vec<u16> = Vec::with_capacity(256);
    cmdline.push(b'"' as u16);
    cmdline.extend(exe_path.encode_wide());
    cmdline.push(b'"' as u16);
    cmdline.extend(" /prometheus ".encode_utf16());
    cmdline.extend(mode.encode_utf16());
    for arg in &passthrough {
        cmdline.push(b' ' as u16);
        push_quoted_arg(&mut cmdline, arg);
    }
    cmdline.push(0);

    let mut si: StartupInfoW = unsafe { zeroed() };
    si.cb = size_of::<StartupInfoW>() as u32;
    let mut pi: ProcessInformation = unsafe { zeroed() };
    let ok = unsafe {
        CreateProcessW(
            exe_wide.as_ptr(),
            cmdline.as_mut_ptr(),
            null_mut(),
            null_mut(),
            0,
            CREATE_SUSPENDED,
            null_mut(),
            null(),
            &mut si,
            &mut pi,
        )
    };
    if ok == 0 {
        return 2;
    }

    patch_suspended_process(pi.h_process);
    let resume_result = unsafe { ResumeThread(pi.h_thread) };
    unsafe {
        CloseHandle(pi.h_thread);
        CloseHandle(pi.h_process);
    }
    ensure_controller_running();
    if resume_result == u32::MAX {
        3
    } else {
        0
    }
}

fn main() {
    std::process::exit(run());
}
