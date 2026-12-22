"""Микрофон, распознавание речи и озвучка. Всё считается на процессоре этого ПК."""
import collections
import queue
import re
import threading
import time
import zlib

import numpy as np

from common import HERE

RATE = 16000
BLOCK = 480  # 30 мс
# Фразы, которые Whisper выдумывает на тишине и шуме.
JUNK = re.compile(r"субтитр|dimatorzok|продолжение следует|спасибо за просмотр|редактор .*корректор", re.I)


PROMPT = ("Мастер, гоблин, друид, Фаэрун. Астарион, Шэдоухарт, Гейл, Лаэзель, Уилл, Карлах, Хальсин, "
          "Минтара, Джахейра, Зевлор, Рафаил.")


class Segmenter:
    """Режет поток на фразы по паузам. Порог подстраивается под шум комнаты."""

    def __init__(self, pause_sec, threshold=0.0):
        self.pause = max(1, int(pause_sec * RATE / BLOCK))
        self.fixed = threshold
        self.noise = 0.003
        self.before = collections.deque(maxlen=10)
        self.reset()

    def reset(self):
        self.active, self.blocks, self.quiet, self.hot = False, [], 0, 0
        self.before.clear()

    def feed(self, block):
        """Возвращает None, "start", "cancel" или готовую фразу (массив)."""
        rms = float(np.sqrt(np.mean(block ** 2)))
        loud = rms > (self.fixed or max(0.008, self.noise * 3.5))
        if not self.active:
            self.before.append(block)
            if not loud:
                self.noise = 0.97 * self.noise + 0.03 * rms
                self.hot = 0
                return None
            self.hot += 1
            if self.hot < 4:
                return None
            self.active, self.blocks, self.quiet = True, list(self.before), 0
            return "start"
        self.blocks.append(block)
        self.quiet = 0 if loud else self.quiet + 1
        if self.quiet < self.pause and len(self.blocks) * BLOCK < 25 * RATE:
            return None
        voiced = len(self.blocks) - self.quiet - 6  # минус тишина, захваченная перед фразой
        audio = np.concatenate(self.blocks)
        self.reset()
        return audio if voiced * BLOCK > 0.2 * RATE else "cancel"


class Loudness:
    """Шёпот, обычная речь или крик относительно привычной громкости игрока."""

    def __init__(self):
        self.usual = None

    def judge(self, audio):
        level = float(np.percentile(np.abs(audio), 95))
        if self.usual is None:
            self.usual = level
        ratio = level / max(self.usual, 1e-6)
        kind = "whisper" if ratio < 0.35 else "shout" if ratio > 2.2 else "normal"
        if kind == "normal":
            self.usual = 0.9 * self.usual + 0.1 * level
        return kind


class Listener(threading.Thread):
    def __init__(self, cfg, outbox, speaker):
        super().__init__(daemon=True)
        from faster_whisper import WhisperModel
        self.cfg, self.out, self.speaker = cfg, outbox, speaker
        print("Загружаю распознавание речи (первый раз скачивается модель)...")
        self.model = WhisperModel(cfg["whisper_model"], device="cpu", compute_type="int8", cpu_threads=4)
        self.loudness = Loudness()

    def recognise(self, audio):
        segments, _ = self.model.transcribe(audio, language="ru", beam_size=2, vad_filter=True,
                                            condition_on_previous_text=False,
                                            initial_prompt=PROMPT)
        text = " ".join(s.text.strip() for s in segments if s.no_speech_prob < 0.7).strip()
        return "" if JUNK.search(text) else text

    def run(self):
        import sounddevice as sd
        blocks = queue.Queue()
        seg = Segmenter(self.cfg["pause_sec"], self.cfg["mic_threshold"])
        with sd.InputStream(samplerate=RATE, blocksize=BLOCK, channels=1, dtype="float32",
                            device=self.cfg["mic_device"], callback=lambda d, *_: blocks.put(d[:, 0].copy())):
            print("Микрофон включён. Говорите.")
            while True:
                block = blocks.get()
                if self.speaker and self.speaker.busy.is_set() and self.cfg["mute_mic_while_npc_speaks"]:
                    if seg.active:
                        self.out.send({"speaking": False})
                    seg.reset()
                    continue
                result = seg.feed(block)
                if result is None:
                    continue
                if isinstance(result, str):
                    self.out.send({"speaking": result == "start"})
                    continue
                text = self.recognise(result)
                if text:
                    kind = self.loudness.judge(result)
                    print(f"Вы ({kind}): {text}")
                    self.out.send({"speaking": False, "text": text, "loud": kind, "look": self.cfg["my_look"]})
                else:
                    self.out.send({"speaking": False})


def own_gemini_key(cfg):
    """У хоста ключ Google уже вписан для ИИ, второй раз просить не нужно."""
    for p in cfg["providers"]:
        if p.get("api_key") and "generativelanguage.googleapis.com" in p["url"]:
            return p["api_key"]
    return ""


class Speaker(threading.Thread):
    def __init__(self, cfg):
        super().__init__(daemon=True)
        from piper import PiperVoice, SynthesisConfig
        self.PiperVoice, self.SynthesisConfig = PiperVoice, SynthesisConfig
        self.voices, self.loaded, self.jobs = cfg["voices"], {}, queue.Queue()
        self.volume = cfg["voice_volume"]
        self.busy = threading.Event()
        self.live = None
        if cfg.get("voice_api_key") or own_gemini_key(cfg):
            from live_voice import LiveVoice
            self.live = LiveVoice(cfg.get("voice_api_key") or own_gemini_key(cfg), cfg["voice_models"])

    def pick(self, npc, gender):
        """У каждого NPC постоянный голос и темп."""
        names = self.voices["female" if "female" in str(gender).lower() else "male"]
        h = zlib.crc32(str(npc).encode())
        return names[h % len(names)], 0.92 + (h // 7 % 20) / 100

    def say(self, msg):
        self.jobs.put(msg)

    def play_live(self, sd, msg):
        from live_voice import NoVoice
        out = None
        try:
            for rate, data in self.live.stream(msg):
                if out is None:
                    self.busy.set()
                    out = sd.OutputStream(samplerate=rate, channels=1, dtype="float32")
                    out.start()
                data = data[:len(data) // 2 * 2]
                out.write((np.frombuffer(data, "<i2").astype(np.float32) / 32768 * self.volume).reshape(-1, 1))
            return out is not None
        except NoVoice as e:
            print("Живая озвучка недоступна, говорит запасной голос:", e)
            return False
        finally:
            if out is not None:
                out.stop()
                out.close()

    def run(self):
        import sounddevice as sd
        while True:
            msg = self.jobs.get()
            try:
                if self.live and self.play_live(sd, msg):
                    time.sleep(0.2)
                    continue
                name, speed = self.pick(msg.get("npc"), msg.get("gender"))
                if name not in self.loaded:
                    self.loaded[name] = self.PiperVoice.load(HERE / "voices" / f"{name}.onnx")
                for chunk in self.loaded[name].synthesize(msg["text"], self.SynthesisConfig(length_scale=speed)):
                    self.busy.set()
                    sd.play(chunk.audio_float_array * self.volume, chunk.sample_rate)
                    sd.wait()
                time.sleep(0.2)
            except Exception as e:
                print("Озвучка не сработала:", e)
            finally:
                self.busy.clear()
