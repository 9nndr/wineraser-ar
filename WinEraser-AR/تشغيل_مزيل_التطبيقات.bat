@echo off
chcp 65001 >nul
title WinEraser AR - مزيل التطبيقات الشامل
color 0B

:: Check for Administrator privileges and auto-elevate
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo [!] جاري طلب صلاحيات المسؤول لحذف تطبيقات النظام...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

echo.
echo   ======================================================
echo     WinEraser AR  ^|  مِمْحاة ويندوز - مزيل التطبيقات الشامل
echo   ======================================================
echo.
echo   [*] جاري تشغيل الخادم المحلي وفتح الواجهة...
echo.

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0WinEraserServer.ps1"
if %errorlevel% neq 0 (
    echo.
    echo [X] حدث خطأ أثناء التشغيل.
    pause
)
