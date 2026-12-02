@echo off
rem Lance PC Update Hub (demande les droits administrateur automatiquement)
start "" powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0PCUpdateHub.ps1"
