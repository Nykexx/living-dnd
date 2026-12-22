@echo off
chcp 65001 >nul
cd /d "%~dp0"
where py >nul 2>nul || (echo Установите Python 3.12 с python.org и запустите снова. & pause & exit /b 1)
py -3 -m venv companion\venv || (pause & exit /b 1)
companion\venv\Scripts\python -m pip install -r companion\requirements.txt || (pause & exit /b 1)
if not exist companion\voices mkdir companion\voices
companion\venv\Scripts\python -m piper_tts.download_voices --download-dir companion\voices ru_RU-dmitri-medium ru_RU-ruslan-medium ru_RU-denis-medium ru_RU-irina-medium || (pause & exit /b 1)
companion\venv\Scripts\python -c "import sys; sys.path.insert(0, 'companion'); import common; common.load_settings()"
if not exist "%LOCALAPPDATA%\Larian Studios\Baldur's Gate 3\Mods" mkdir "%LOCALAPPDATA%\Larian Studios\Baldur's Gate 3\Mods"
copy /y LivingDnD.pak "%LOCALAPPDATA%\Larian Studios\Baldur's Gate 3\Mods\" || (pause & exit /b 1)
echo.
echo Готово. Хосту: впишите ключ ИИ в companion\settings.json, см. README.md
echo Затем включите мод Living DnD в BG3 Mod Manager и запустите start.bat
pause
