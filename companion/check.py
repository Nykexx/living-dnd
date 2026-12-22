"""Проверка установки: что готово, а что нет. Игру запускать не нужно."""
import time

from common import HERE, active_providers, exchange_dir, load_settings


def step(name, fn):
    try:
        print(f"[ OK ] {name}: {fn()}")
    except BaseException as e:
        print(f"[ОШИБКА] {name}: {e}")


def main():
    cfg = load_settings()

    def folder():
        path = exchange_dir(cfg)
        mod = path.parent.parent / "Mods" / "LivingDnD.pak"
        if not mod.exists():
            raise RuntimeError("нет файла " + str(mod))
        return mod

    def ai(provider):
        from brain import Brain
        t = time.time()
        a = Brain({**cfg, "providers": [provider]}).think('Верни JSON {"say": "приветствие"}', "Поздоровайся по-русски как стражник.")
        return f"{a.get('say')} ({time.time() - t:.1f} с)"

    def voices():
        names = [n for group in cfg["voices"].values() for n in group]
        missing = [n for n in names if not (HERE / "voices" / f"{n}.onnx").exists()]
        if missing:
            raise RuntimeError("не скачаны: " + ", ".join(missing))
        return f"{len(names)} шт."

    def hearing():
        import numpy as np
        import sounddevice as sd
        from voice import RATE, Listener
        listener = Listener(cfg, None, None)
        print("Скажите что-нибудь, слушаю 5 секунд...")
        audio = sd.rec(5 * RATE, samplerate=RATE, channels=1, dtype="float32", device=cfg["mic_device"])
        sd.wait()
        audio = audio[:, 0]
        if float(np.abs(audio).max()) < 0.01:
            raise RuntimeError("тишина, проверьте микрофон")
        t = time.time()
        return f"\"{listener.recognise(audio)}\" ({time.time() - t:.1f} с)"

    step("Мод на месте", folder)
    for p in active_providers(cfg):
        step("ИИ " + p["name"], lambda p=p: ai(p))
    if not active_providers(cfg):
        print("[  - ] ИИ: ключей нет, это нормально для всех, кроме хоста")
    def live():
        from live_voice import LiveVoice
        from voice import own_gemini_key
        key = cfg.get("voice_api_key") or own_gemini_key(cfg)
        if not key:
            return "ключа нет, будет запасной голос"
        t, size = time.time(), 0
        first = None
        for _, data in LiveVoice(key, cfg["voice_models"]).stream({"npc": "x", "gender": "Male", "race": "goblin",
                                                                   "mood": "испуганно", "text": "Только не бей!"}):
            first = first or time.time() - t
            size += len(data)
        return f"{size / 48000:.1f} с звука, начало через {first:.1f} с"

    step("Живая озвучка", live)
    step("Запасные голоса", voices)
    step("Микрофон и распознавание", hearing)


if __name__ == "__main__":
    main()
