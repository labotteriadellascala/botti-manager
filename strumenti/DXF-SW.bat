@echo off
rem Esporta i DXF (profili 1:1) di tutte le parti dell'assieme aperto in SolidWorks
rem nella cartella DXF\ accanto all'assieme, e apre l'anteprima nel browser.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0dxf-sw.ps1"
