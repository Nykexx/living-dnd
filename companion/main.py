"""Программа-спутник Living DnD. Запуск: python main.py [--text]"""
import argparse
import queue
import threading
import time

from brain import Brain
from common import Inbox, Outbox, active_providers, exchange_dir, load_settings


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--text", action="store_true", help="печатать реплики вместо микрофона")
    args = ap.parse_args()
    cfg = load_settings()
    folder = exchange_dir(cfg)
    print("Папка обмена:", folder)

    mic, say = Outbox(folder / "mic.json"), Inbox(folder / "say.json")
    speaker = None
    if cfg["tts"]:
        try:
            from voice import Speaker
            speaker = Speaker(cfg)
            speaker.start()
        except Exception as e:
            print("Озвучка выключена:", e)

    jobs = queue.Queue()
    requests = None
    if active_providers(cfg):
        print("Режим хоста, ИИ:", ", ".join(p["name"] for p in active_providers(cfg)))
        brain, results, requests = Brain(cfg), Outbox(folder / "res.json"), Inbox(folder / "req.json")

        def think():
            while True:
                answer = brain.answer(jobs.get())
                if answer.get("error"):
                    print("Ошибка ИИ:", answer["error"])
                results.send(answer)
        threading.Thread(target=think, daemon=True).start()
    else:
        print("Режим игрока: ключа нет, за NPC думает ПК хоста.")

    if args.text:
        def typed():
            while True:
                text = input()
                if text.strip():
                    mic.send({"speaking": False, "text": text.strip(), "loud": "normal", "look": cfg["my_look"]})
        threading.Thread(target=typed, daemon=True).start()
        print("Пишите реплики и нажимайте Enter.")
    else:
        from voice import Listener
        Listener(cfg, mic, speaker).start()

    try:
        while True:
            for m in say.poll():
                print(f"{m.get('name')}: {m['text']}")
                if speaker:
                    speaker.say(m)
            if requests:
                for r in requests.poll():
                    jobs.put(r)
            time.sleep(0.15)
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
