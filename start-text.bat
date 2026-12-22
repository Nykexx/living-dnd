@echo off
chcp 65001 >nul
cd /d "%~dp0"
companion\venv\Scripts\python companion\main.py --text
pause
