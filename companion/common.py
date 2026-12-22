"""Пути, настройки и файловый обмен с игрой."""
import json
import os
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
KEEP = 30

DEFAULTS = {
    # Используются только сервисы с ключом, сверху вниз. Лимит кончился: берётся следующий.
    "providers": [
        {"name": "Qwen (OpenRouter)", "api_key": "", "model": "qwen/qwen3.7-flash", "min_interval_sec": 0,
         "url": "https://openrouter.ai/api/v1/chat/completions"},
        {"name": "DeepSeek", "api_key": "", "model": "deepseek-flash", "min_interval_sec": 0,
         "url": "https://api.deepseek.com/chat/completions"},
        # Ключ Google впишите в обе строки: дневной лимит у каждой модели свой.
        {"name": "Gemini 1", "api_key": "", "model": "gemini-3.1-flash-lite", "per_minute": 14,
         "url": "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"},
        {"name": "Gemini 2", "api_key": "", "model": "gemini-3.5-flash-lite", "per_minute": 14,
         "url": "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"},
        {"name": "Groq", "api_key": "", "model": "openai/gpt-oss-120b", "min_interval_sec": 2,
         "url": "https://api.groq.com/openai/v1/chat/completions"},
        {"name": "OpenRouter free", "api_key": "", "model": "openrouter/free", "min_interval_sec": 3,
         "url": "https://openrouter.ai/api/v1/chat/completions"},
        {"name": "Mistral", "api_key": "", "model": "mistral-small-latest", "min_interval_sec": 1.1,
         "url": "https://api.mistral.ai/v1/chat/completions"},
    ],
    # Как NPC видят вашего героя, например: "толстый, усатый, вечно пьяный". У каждого игрока своё.
    "my_look": "",
    "swearing": "strong",
    "game_dir": "",
    "whisper_model": "small",
    "pause_sec": 1.5,
    "mic_device": None,
    "mic_threshold": 0.0,
    "mute_mic_while_npc_speaks": True,
    "tts": True,
    "voice_volume": 1.0,
    # Живая озвучка с эмоциями: свой ключ Google AI Studio у каждого игрока. Хосту можно не вписывать, возьмётся ключ ИИ.
    "voice_api_key": "",
    "voice_models": ["gemini-3.8-flash-tts", "gemini-3.8-flash-lite-tts", "gemini-3.1-flash-tts-preview"],
    "voices": {"male": ["ru_RU-dmitri-medium", "ru_RU-ruslan-medium", "ru_RU-denis-medium"],
               "female": ["ru_RU-irina-medium"]},
}


def load_settings():
    path = HERE / "settings.json"
    if not path.exists():
        path.write_text(json.dumps(DEFAULTS, ensure_ascii=False, indent=2), encoding="utf-8")
    user = json.loads(path.read_text(encoding="utf-8-sig"))
    return {**DEFAULTS, **user}


def active_providers(cfg):
    return [p for p in cfg["providers"] if p.get("api_key")]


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
