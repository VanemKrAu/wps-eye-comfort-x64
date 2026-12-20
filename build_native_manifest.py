"""Pin private native entry points and hardcoded RVAs to the exact, locally verified WPS binaries.

WARNING: Adapting to a newer WPS build MUST re-verify every hardcoded RVA and vtable slot
via disassembly and live readback testing. Never blindly refresh hashes alone.

Usage:
  python build_native_manifest.py
  python build_native_manifest.py --root "D:\\WPS Office\\12.1.0.26885\\office6"

The WPS office6 directory is auto-detected from the registry / common install roots,
or can be supplied via --root or the WPS_OFFICE6_ROOT environment variable.
"""
import argparse
import hashlib
import json
import os
import re
import sys
from pathlib import Path

import pefile

PROJECT = Path(__file__).resolve().parent
OUTPUT = PROJECT / 'native' / 'v3'
PINNED_VERSION = '12.1.0.26885'

# Core shared DLLs loaded by Writer (wps.exe), Presentation (wpp.exe), and Spreadsheets (et.exe)
COMMON_DLLS = (
    'kshell.dll',
    'ksolite.dll',
    'kprometheus.dll',
    'kso.dll',
    'Qt5CoreKso.dll',
    'Qt5GuiKso.dll',
    'Qt5WidgetsKso.dll',
)
WRITER_ONLY_DLLS = ('wpsmain.dll',)
HOST_EXES = ('wps.exe', 'wpp.exe', 'et.exe')
EXTRA_VERIFY_DLLS = ('etmain.dll',)
FILES = HOST_EXES + WRITER_ONLY_DLLS + COMMON_DLLS + EXTRA_VERIFY_DLLS

# Exact byte signatures guarding hardcoded RVAs in display_options.h for WPS 12.1.0.26885 x64:
#   wpsmain.dll + 0x9c39c8 -> IKApplication options interface GUID
#   wpsmain.dll + 0x99360  -> display options context setup prologue
WPSMAIN_RVA_SIGNATURES = {
    0x9C39C8: '59341d7b7c64314eb968965975674158',
    0x99360: '40534883ec208b0dec20f700',
}


def digest(path: Path) -> str:
    with path.open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()


def _looks_like_office6(directory: Path) -> bool:
    return (
        (directory / 'wps.exe').is_file()
        and (directory / 'wpsmain.dll').is_file()
        and (directory / 'kshell.dll').is_file()
    )


def pick_office6(base: Path) -> Path | None:
    if not base.exists():
        return None
    if base.is_file():
        base = base.parent
    for candidate in (base, base / 'office6', base / PINNED_VERSION / 'office6'):
        if _looks_like_office6(candidate):
            return candidate
    preferred = base / PINNED_VERSION / 'office6'
    if _looks_like_office6(preferred):
        return preferred
    try:
        children = [p for p in base.iterdir() if p.is_dir()]
    except OSError:
        return None
    for child in sorted(children, key=lambda p: p.name, reverse=True):
        for candidate in (child / 'office6', child):
            if _looks_like_office6(candidate):
                return candidate
    return None


def _read_reg_string(hive: int, view: int, subkey: str, value_name: str) -> str | None:
    try:
        import winreg
    except ImportError:
        return None
    try:
        with winreg.OpenKey(hive, subkey, 0, winreg.KEY_READ | view) as key:
            value, _ = winreg.QueryValueEx(key, value_name)
            return value
    except OSError:
        return None


def discover_office6() -> Path | None:
    env_root = os.environ.get('WPS_OFFICE6_ROOT')
    if env_root:
        found = pick_office6(Path(env_root))
        if found:
            return found

    registry_candidates: list[str] = []
    try:
        import winreg
    except ImportError:
        winreg = None
    if winreg is not None:
        for hive in (winreg.HKEY_CURRENT_USER, winreg.HKEY_LOCAL_MACHINE):
            view = winreg.KEY_WOW64_64KEY
            for subkey, value_name in (
                (r'Software\Microsoft\Windows\CurrentVersion\App Paths\wps.exe', ''),
                (r'Software\Kingsoft\Office\6.0\Common\InstallRoot', 'Path'),
                (r'Software\Kingsoft\Office\6.0\Common\InstallRoot', ''),
            ):
                value = _read_reg_string(hive, view, subkey, value_name)
                if value:
                    registry_candidates.append(str(value))

    for raw in registry_candidates:
        cleaned = os.path.expandvars(raw.strip().strip('"'))
        if not cleaned:
            continue
        path = Path(cleaned)
        found = pick_office6(path if path.is_dir() else path.parent)
        if found:
            return found

    for common_root in (
        r'C:\Program Files\WPS Office',
        r'C:\Program Files (x86)\WPS Office',
        r'D:\WPS Office',
        r'D:\Program Files\WPS Office',
    ):
        found = pick_office6(Path(common_root))
        if found:
            return found
    return None


def verify_rva_signatures(root: Path) -> None:
    pe = pefile.PE(str(root / 'wpsmain.dll'), fast_load=True)
    try:
        for rva, expected_hex in WPSMAIN_RVA_SIGNATURES.items():
            actual_hex = pe.get_data(rva, len(expected_hex) // 2).hex()
            if actual_hex != expected_hex:
                raise RuntimeError(
                    f'wpsmain.dll + {hex(rva)} byte signature mismatch: '
                    f'expected {expected_hex}, got {actual_hex}. '
                    'Do NOT refresh hashes without re-verifying RVAs via disassembly!'
                )
    finally:
        pe.close()


def main() -> int:
    parser = argparse.ArgumentParser(description='Build native/v3/manifest.json for WPS 12.1.0.26885 x64')
    parser.add_argument('--root', default=None, help='Path to WPS office6 directory or WPS install root')
    args = parser.parse_args()

    if args.root:
        root = pick_office6(Path(args.root))
        if root is None:
            print(f'ERROR: invalid WPS office6 directory: {args.root}', file=sys.stderr)
            return 1
    else:
        root = discover_office6()
        if root is None:
            print(
                'ERROR: WPS Office (office6) not found. Pass --root or set WPS_OFFICE6_ROOT.',
                file=sys.stderr,
            )
            return 1

    missing_files = [name for name in FILES if not (root / name).is_file()]
    if missing_files:
        print(f'ERROR: required WPS files missing in {root}: ' + ', '.join(missing_files), file=sys.stderr)
        return 1

    verify_rva_signatures(root)
    exports = set()
    for name in FILES:
        pe = pefile.PE(str(root / name), fast_load=True, max_symbol_exports=100000)
        try:
            pe.parse_data_directories(
                directories=[pefile.DIRECTORY_ENTRY['IMAGE_DIRECTORY_ENTRY_EXPORT']]
            )
            exports.update(
                s.name.decode()
                for s in getattr(
                    pe, 'DIRECTORY_ENTRY_EXPORT', type('Empty', (), {'symbols': []})()
                ).symbols
                if s.name
            )
        finally:
            pe.close()

    required = set()
    for path in (PROJECT / 'native/v3-src').glob('*'):
        if path.suffix in ('.h', '.cpp'):
            required.update(re.findall(r'"(\?[^"\r\n]+)"', path.read_text('utf-8')))
    missing = required - exports
    if missing:
        raise RuntimeError('WPS native exports missing: ' + ', '.join(sorted(missing)))

    data = {
        'protocol': 4,
        'wps_version': PINNED_VERSION,
        'machine': 'x64',
        'agent_sha256': digest(OUTPUT / 'WpsNativeEyeV3.dll'),
        'common_dlls': list(COMMON_DLLS),
        'writer_dlls': list(WRITER_ONLY_DLLS),
        'host_exes': list(HOST_EXES),
        'wps_files': {name: digest(root / name) for name in FILES},
    }
    (OUTPUT / 'manifest.json').write_text(json.dumps(data, indent=2), encoding='utf-8')
    print(
        f'Native v3 (protocol 4, x64, Writer+PPT+ET skin + atomic page options) '
        f'built and pinned to WPS {PINNED_VERSION} x64 from {root}.'
    )
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
