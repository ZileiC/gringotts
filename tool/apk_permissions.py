#!/usr/bin/env python3
"""APK permission audit (T-16 P0-1).

Unpacks AndroidManifest.xml from a built APK and asserts the compiled manifest
carries android.permission.INTERNET. Release manifests used to ship without it
(the permission lived only in the debug/profile manifests), which made every AI
request fail with SocketException on a real phone.

Method (fixed by management, 2026-09-17): the compiled manifest is binary AXML,
but its string pool is UTF-16-LE, so decoding the raw bytes as utf-16-le and
searching for the permission name is sufficient.

Usage:
    python tool/apk_permissions.py [path/to/app-release.apk]
"""
from __future__ import annotations

import sys
import zipfile

REQUIRED = "android.permission.INTERNET"
DEFAULT_APK = "build/app/outputs/flutter-apk/app-release.apk"


def read_manifest(apk_path: str) -> bytes:
    with zipfile.ZipFile(apk_path) as zf:
        return zf.read("AndroidManifest.xml")


def main() -> int:
    apk = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_APK
    raw = read_manifest(apk)
    text = raw.decode("utf-16-le", errors="ignore")
    present = REQUIRED in text
    print(f"APK={apk}")
    print(f"manifest_bytes={len(raw)}")
    print(f"{REQUIRED}={present}")
    if not present:
        print("AUDIT_FAIL")
        return 1
    print("AUDIT_OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
