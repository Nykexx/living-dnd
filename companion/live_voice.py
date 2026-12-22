"""Живая озвучка через Gemini: актёрская подача, эмоции, голос по расе и полу. Нужен ключ Google."""
import base64
import json
import re
import time
import urllib.error
import urllib.request
import zlib

URL = "https://generativelanguage.googleapis.com/v1beta/models/{}:streamGenerateContent?alt=sse"
MALE = ["Puck", "Charon", "Fenrir", "Orus", "Enceladus", "Iapetus", "Umbriel", "Algieba", "Algenib", "Rasalgethi", "Alnilam",
        "Schedar", "Achird", "Zubenelgenubi", "Sadachbia", "Sadaltager"]
FEMALE = ["Zephyr", "Kore", "Leda", "Aoede", "Callirrhoe", "Autonoe", "Despina", "Erinome", "Laomedeia", "Achernar", "Gacrux",
          "Pulcherrima", "Vindemiatrix", "Sulafat"]
RACES = {"goblin": "визгливым гоблинским голосом", "halforc": "низким рычащим голосом", "dwarf": "густым хрипловатым голосом",
         "duergar": "глухим мрачным голосом", "gnome": "тонким бойким голосом", "halfling": "живым звонким голосом",
         "drow": "холодным вкрадчивым голосом", "elf": "мелодичным надменным голосом", "tiefling": "дерзким голосом с хрипотцой",
         "githyanki": "резким отрывистым голосом", "dragonborn": "раскатистым басом"}


class NoVoice(Exception):
    pass


def pcm(data):
    """Модели отдают либо голый звук, либо WAV с заголовком."""
    if data[:4] == b"RIFF":
        i = data.find(b"data")
        return data[i + 8:]
    return data


class LiveVoice:
    def __init__(self, key, models, url=URL):
        self.key, self.url = key, url
        self.models = [{"name": m, "until": 0.0, "fails": 0} for m in models]

    def cast(self, msg):
        names = FEMALE if "female" in str(msg.get("gender")).lower() else MALE
        return names[zlib.crc32(str(msg.get("npc")).encode()) % len(names)]

    def prompt(self, msg):
        manner = RACES.get(msg.get("race"), "живым голосом")
        mood = re.sub(r"[^\w\s,-]", "", str(msg.get("mood") or ""))[:80].strip() or "естественно, с характером"
        return f"Сыграй реплику как актёр, по-русски, {manner}, {mood}: {msg['text']}"

    def stream(self, msg):
        """Отдаёт куски звука (частота, байты int16). NoVoice, если ни одна модель не ответила."""
        errors = []
        for m in self.models:
            if time.monotonic() < m["until"]:
                continue
            started = False
            try:
                for piece in self._ask(m["name"], msg):
                    started = True
                    yield piece
                if started:
                    m["fails"] = 0
                    return
                errors.append(f"{m['name']}: пустой ответ")  # например, модель отказалась читать текст
            except urllib.error.HTTPError as e:
                detail = e.read().decode("utf-8", "replace")
                m["fails"] += 1
                m["until"] = time.monotonic() + (3600 if e.code in (400, 401, 403, 404) or "PerDay" in detail
                                                 else min(1800, 30 * 4 ** (m["fails"] - 1)))
                errors.append(f"{m['name']}: " + ("дневной лимит" if "PerDay" in detail else f"HTTP {e.code}"))
            except (OSError, ValueError) as e:
                m["until"] = time.monotonic() + 20
                errors.append(f"{m['name']}: {e}")
            if started:
                return  # часть уже прозвучала, повторять с начала нельзя
        raise NoVoice("; ".join(errors) or "все модели на паузе")

    def _ask(self, model, msg):
        body = {"contents": [{"role": "user", "parts": [{"text": self.prompt(msg)}]}],
                "generationConfig": {"responseModalities": ["AUDIO"], "speechConfig": {
                    "voiceConfig": {"prebuiltVoiceConfig": {"voiceName": self.cast(msg)}}}}}
        req = urllib.request.Request(self.url.format(model), json.dumps(body).encode(), {
            "Content-Type": "application/json", "User-Agent": "living-dnd", "x-goog-api-key": self.key})
        with urllib.request.urlopen(req, timeout=12) as r:
            for line in r:
                if not line.startswith(b"data:"):
                    continue
                for c in json.loads(line[5:]).get("candidates") or []:
                    for part in (c.get("content") or {}).get("parts") or []:
                        blob = part.get("inlineData") or {}
                        if blob.get("data"):
                            rate = re.search(r"rate=(\d+)", blob.get("mimeType", ""))
                            yield int(rate[1]) if rate else 24000, pcm(base64.b64decode(blob["data"]))
