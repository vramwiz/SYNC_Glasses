@echo off
setlocal

rem Copyright (c) 2026 VRAMの魔術師
rem SPDX-License-Identifier: GPL-3.0-only
rem Package the SYNC_Glasses AUF2, notices and corresponding source locally.
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0make_release_zip.ps1" %*
exit /b %errorlevel%
