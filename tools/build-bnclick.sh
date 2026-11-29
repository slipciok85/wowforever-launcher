#!/usr/bin/env bash
# Rebuilds tools/bnclick.exe (embedded in wowforever-launcher.sh as base64).
# Needs clang, lld-link and llvm-dlltool – no MinGW or Windows SDK.
set -euo pipefail
cd "$(dirname "$0")"
t="$(mktemp -d)"
printf 'LIBRARY user32.dll\nEXPORTS\nEnumWindows\nEnumChildWindows\nGetWindowTextW\nGetClassNameW\nIsWindowVisible\nIsIconic\nGetClientRect\nShowWindow\nSetForegroundWindow\nBringWindowToTop\nkeybd_event\nPostMessageW\n' >"$t/user32.def"
printf 'LIBRARY kernel32.dll\nEXPORTS\nSleep\nExitProcess\nGetCommandLineW\nGetStdHandle\nWriteFile\n' >"$t/kernel32.def"
llvm-dlltool -m i386:x86-64 -d "$t/user32.def" -l "$t/user32.lib"
llvm-dlltool -m i386:x86-64 -d "$t/kernel32.def" -l "$t/kernel32.lib"
clang --target=x86_64-pc-windows-msvc -O2 -ffreestanding -fno-stack-protector -c bnclick.c -o "$t/bnclick.obj"
lld-link /nologo /entry:start /subsystem:console /nodefaultlib /out:bnclick.exe "$t/bnclick.obj" "$t/user32.lib" "$t/kernel32.lib"
rm -rf "$t"
echo "built: $(base64 -w0 bnclick.exe | wc -c) base64 chars – paste into BNCLICK_B64 in wowforever-launcher.sh"
