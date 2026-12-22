"""Пути, настройки и файловый обмен с игрой."""
import json
import os
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
KEEP = 30

DEFAULTS = {
    "api_key": "",
    "url": "https://api.mistral.ai/v1/chat/completions",
    "model": "mistral-small-latest",
    "min_interval_sec": 1.1,
    "retry_sec": 1.5,
    "fallback": {"api_key": "", "url": "https://api.deepseek.com/chat/completions", "model": "deepseek-flash"},
    "swearing": "strong",
    "game_dir": "",
    "whisper_model": "small",
    "pause_sec": 1.5,
    "mic_device": None,
    "mic_threshold": 0.0,
    "mute_mic_while_npc_speaks": True,
    "tts": True,
    "voice_volume": 1.0,
    "voices": {"male": ["ru_RU-dmitri-medium", "ru_RU-ruslan-medium", "ru_RU-denis-medium"],
               "female": ["ru_RU-irina-medium"]},
}


def load_settings():
    path = HERE / "settings.json"
    if not path.exists():
        path.write_text(json.dumps(DEFAULTS, ensure_ascii=False, indent=2), encoding="utf-8")
    user = json.loads(path.read_text(encoding="utf-8-sig"))
    return {**DEFAULTS, **user}


def exchange_dir(cfg):
    if cfg["game_dir"]:
        base = Path(cfg["game_dir"])
    else:
        local = os.environ.get("LOCALAPPDATA")
        if not local:
            raise SystemExit("Укажите game_dir в settings.json (папка 'Baldur's Gate 3' в AppData\\Local\\Larian Studios).")
        base = Path(local) / "Larian Studios" / "Baldur's Gate 3"
    path = base / "Script Extender" / "LivingDnD"
    path.mkdir(parents=True, exist_ok=True)
    return path


def write_atomic(path, text):
    tmp = path.with_suffix(".tmp")
    tmp.write_text(text, encoding="utf-8")
    for _ in range(40):
        try:
            os.replace(tmp, path)
            return
        except PermissionError:  # игра читает файл в этот момент
            time.sleep(0.025)
    raise OSError(f"Не удалось записать {path}")


class Outbox:
    def __init__(self, path):
        self.path, self.session, self.next, self.msgs = path, str(time.time_ns()), 1, []
        self._save()

    def _save(self):
        write_atomic(self.path, json.dumps({"session": self.session, "msgs": self.msgs}, ensure_ascii=False))

    def send(self, msg):
        self.msgs = (self.msgs + [{**msg, "id": self.next}])[-KEEP:]
        self.next += 1
        self._save()


class Inbox:
    def __init__(self, path):
        self.path, self.session, self.last, self.primed = path, None, 0, False

    def poll(self):
        first, self.primed = not self.primed, True
        try:
            data = json.loads(self.path.read_text(encoding="utf-8"))
        except (OSError, ValueError):  # файла нет или игра его дописывает
            return []
        if data["session"] != self.session:
            self.session, self.last = data["session"], 0
        fresh = [m for m in data["msgs"] if m["id"] > self.last]
        if fresh:
            self.last = fresh[-1]["id"]
        return [] if first else fresh
