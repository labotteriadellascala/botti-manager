@echo off
rem Estrae la distinta dall'assieme aperto in SolidWorks e la copia negli appunti.
rem Poi in Botti Manager: Prodotti -> Inserimento rapido -> Importa da SolidWorks.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0distinta-sw.ps1"
