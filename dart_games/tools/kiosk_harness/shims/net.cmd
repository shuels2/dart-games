@echo off
REM Harness shim: the kiosk scripts check for administrator rights with
REM `net session`. The harness runs unelevated, so this answers "yes".
REM It is only on PATH inside tools\kiosk_harness runs.
exit /b 0
