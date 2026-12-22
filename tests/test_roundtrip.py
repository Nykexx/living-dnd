"""Сквозная проверка без игры: Lua мода + программа-спутник + поддельный ИИ-сервер."""
import json, struct, sys, tempfile, threading
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

import lz4.block
import numpy as np
from lupa.lua54 import LuaRuntime

ROOT = Path(__file__).resolve().parent.parent
sys.path[:0] = [str(ROOT / "companion"), str(ROOT)]
import build, common, voice
from brain import Brain

LUA = ROOT / "mod/Mods/LivingDnD/ScriptExtender/Lua"
HERO, PAL = "10000000-0000-0000-0000-000000000001", "10000000-0000-0000-0000-000000000002"
GOB, STORY = "20000000-0000-0000-0000-000000000001", "20000000-0000-0000-0000-000000000002"
AST = "c7c13742-bacd-460a-8f65-f864fe41f255"

MOCK = r"""
T = 0; timers = {}; files = {}; logs = {}; calls = {}; sent = {}; listeners = {}; subs = {}; commands = {}; die = 10
ModuleUUID = "x"
local function channel(name)
  local c = {name = name}
  function c:SetHandler(f) c.h = f end
  function c:SendToServer(d) table.insert(sent, {name, d}) end
  function c:Broadcast(d) table.insert(sent, {name, d}) end
  return c
end
local function event(n) return {Subscribe = function(_, f) subs[n] = f end} end
Ext = {
  Net = {CreateChannel = function(_, n) return channel(n) end},
  Timer = {MonotonicTime = function() return T end, ClockEpoch = function() return 1 end,
    WaitForRealtime = function(ms, f) table.insert(timers, {T + ms, f}) end},
  IO = {LoadFile = function(p) return py_load(p) end, SaveFile = function(p, s) py_save(p, s) end},
  Json = {Parse = function(s) return py_parse(s) end, Stringify = function(t) return py_dump(t) end},
  Utils = {Print = function(s) table.insert(logs, s) end, PrintError = function(s) error(s, 0) end},
  Events = {SessionLoaded = event("SessionLoaded"), KeyInput = event("KeyInput")},
  Osiris = {RegisterListener = function(n, a, w, f) listeners[n] = f end},
  RegisterConsoleCommand = function(n, f) commands[n] = f end,
  Entity = {},
}
function Ext.Require(p) py_require(p) end
function advance(ms)
  local stop = T + ms
  while true do
    table.sort(timers, function(a, b) return a[1] < b[1] end)
    if not timers[1] or timers[1][1] > stop then break end
    local t = table.remove(timers, 1); T = t[1]; t[2]()
  end
  T = stop
end
people = {}
function person(g, name, x, player, tpl)
  people[g] = {name = name, player = player, dead = 0, combat = 0,
    e = {Uuid = {EntityUuid = g}, Transform = {Transform = {Translate = {x, 0, 0}}}, ServerCharacter = {Template = {Name = tpl or "GOB_X"}}}}
end
local function P(g) return people[string.sub(g, -36)] end
Ext.Entity.Get = function(g) return P(g).e end
Ext.Entity.GetAllEntitiesWithComponent = function() local o = {}; for _, p in pairs(people) do table.insert(o, p.e) end; return o end
users = {}
Osi = setmetatable({
  GetDisplayName = function(g) return g end, ResolveTranslatedString = function(g) return P(g).name end,
  GetCurrentCharacter = function(u) return "Hero_" .. users[u] end, GetReservedUserID = function() return 65537 end,
  IsDead = function(g) return P(g).dead end, IsPlayer = function(g) return P(g).player and 1 or 0 end,
  IsCharacter = function() return 1 end, IsOnStage = function() return 1 end, HasLineOfSight = function() return 1 end,
  IsInCombat = function(g) return P(g).combat end, GetHitpointsPercentage = function() return 100.0 end,
  GetRace = function() return "Goblin" end, GetGender = function() return "Male" end, GetLevel = function() return 1 end, GetRegion = function() return "WLD_Main_A" end,
  GetDistanceTo = function(a, b) return math.abs(P(a).e.Transform.Transform.Translate[1] - P(b).e.Transform.Transform.Translate[1]) end,
  Random = function() return die - 1 end, CalculatePassiveSkill = function() return 13 end,
  GetHostCharacter = function() return users[65537] end,
  SetRelationTemporaryHostile = function(a, b) table.insert(calls, {"hostile", a, b}) end,
  EnterCombat = function(a, b) P(a).combat = 1; table.insert(calls, {"combat", a, b}) end,
}, {__index = function(_, k) if k:sub(1, 2) == "Is" then return function() return 0 end end error("нет Osi." .. k) end})
"""


def to_py(o):
    if hasattr(o, "items") and not isinstance(o, dict):
        d = {k: to_py(v) for k, v in o.items()}
        return [d[i] for i in range(1, len(d) + 1)] if set(d) == set(range(1, len(d) + 1)) else d
    return o


class Fake(BaseHTTPRequestHandler):
    replies, seen, codes = [], [], []

    def do_POST(self):
        Fake.seen.append(json.loads(self.rfile.read(int(self.headers["Content-Length"]))))
        code = Fake.codes.pop(0) if Fake.codes else 200
        self.send_response(code)
        self.end_headers()
        if code == 200:
            r = Fake.replies.pop(0)
            self.wfile.write(json.dumps({"choices": [{"message": {"content": r if isinstance(r, str) else json.dumps(r)}}]}).encode())

    def log_message(self, *a):
        pass


server = HTTPServer(("127.0.0.1", 0), Fake)
threading.Thread(target=server.serve_forever, daemon=True).start()


class Game:
    """Сервер игры и программа хоста, общающиеся через настоящие файлы."""

    def __init__(self):
        self.dir = Path(tempfile.mkdtemp())
        lua = self.lua = LuaRuntime(unpack_returned_tuples=True)
        g = lua.globals()
        path = lambda p: self.dir / p.split("/", 1)[1]
        g.py_load = lambda p: path(p).read_text("utf-8") if path(p).exists() else None
        g.py_save = lambda p, s: path(p).write_text(s, "utf-8") and None
        g.py_parse = lambda s: lua.table_from(json.loads(s), recursive=True)
        g.py_dump = lambda t: json.dumps(to_py(t), ensure_ascii=False)
        g.py_require = lambda p: lua.execute((LUA / p).read_text("utf-8"))
        lua.execute(MOCK)
        lua.execute("math.floor = math.floor")
        cfg = {**common.DEFAULTS, "api_key": "k", "url": f"http://127.0.0.1:{server.server_port}/", "min_interval_sec": 0}
        self.brain = Brain(cfg, self.dir / "memory.json")
        self.out, self.inp = common.Outbox(self.dir / "res.json"), common.Inbox(self.dir / "req.json")
        self.inp.poll()

    def server(self):
        self.lua.globals().users[65537] = HERO
        self.lua.globals().users[131073] = PAL
        for g, n, x, pl, t in [(HERO, "Тав", 0, True, None), (PAL, "Лия", 1, True, None), (GOB, "Гоблин Брак", 5, None, None)]:
            self.lua.globals().person(g, n, x, pl, t)
        self.lua.execute((LUA / "BootstrapServer.lua").read_text("utf-8"))
        self.lua.globals().subs.SessionLoaded()
        return self

    def speak(self, text=None, user=65536, speaking=False, loud="normal"):
        self.lua.globals().Channels.Speech.h(self.lua.table_from({"text": text, "speaking": speaking, "loud": loud}), user)

    def turn(self, ms=2000):
        self.lua.globals().advance(ms)
        reqs = self.inp.poll()
        for r in reqs:
            self.out.send(self.brain.answer(r))
        self.lua.globals().advance(600)
        return reqs

    def said(self):
        r = [to_py(x)[1] for x in self.lua.globals().sent.values()]
        self.lua.execute("sent = {}")
        return r

    def fights(self):
        return [to_py(x) for x in self.lua.globals().calls.values()]


def reply(say="Чего тебе?", severity=0, **k):
    Fake.replies.append({"say": say, "severity": severity, "check": None, "line": 1, **k})


def test_talk_and_memory():
    g = Game().server()
    reply("Проваливай, длинноногий!", remember="Тав назвал своё имя")
    g.speak("Привет, я Тав")
    g.turn()
    assert g.said()[0]["text"] == "Проваливай, длинноногий!"
    reply()
    g.speak("Помнишь меня?")
    g.turn()
    prompt = Fake.seen[-1]["messages"][1]["content"]
    assert "Тав назвал своё имя" in prompt and "Проваливай, длинноногий!" in prompt


def test_insults_warn_then_fight():
    g = Game().server()
    for i in range(2):
        reply("Следи за языком!", 2)
        g.speak("Ты вонючий урод")
        g.turn()
        assert len(g.fights()) == (0 if i == 0 else 2)
    assert g.fights()[1] == ["combat", GOB, HERO]


def test_group_waits_for_everyone_and_blames_right_player():
    g = Game().server()
    g.speak(speaking=True, user=131072)
    g.speak("Мы пришли с миром")
    assert g.turn(5000) == []
    g.speak("Сдохни!", user=131072)
    reply("Ах так!", 3, immediate=True, line=2)
    reqs = g.turn()
    assert [l["name"] for l in reqs[0]["lines"]] == ["Тав", "Лия"]
    assert g.fights()[1] == ["combat", GOB, PAL]


def test_protected_never_attacks():
    g = Game().server()
    g.lua.globals().person(STORY, "Зевлор", 2, None, "S_DEN_Zevlor")
    for _ in range(5):
        reply("Вон отсюда.", 3, immediate=True)
        g.speak("Я тебя убью")
        g.turn()
    assert g.fights() == []


def test_roll_success_and_failure():
    for die, ok in ((18, True), (3, False)):
        g = Game().server()
        g.lua.globals().die = die
        Fake.replies.append({"say": "", "severity": 0, "check": {"skill": "Persuasion", "dc": 15, "goal": "пройти"}, "line": 1})
        reply("Ладно, иди." if ok else "Нет!")
        g.speak("Пропусти нас, вождь ждёт")
        g.turn(), g.turn()
        roll, text = g.said()
        assert ("Успех" in roll["roll"]) == ok and "Убеждение" in roll["roll"], roll
        assert ("УСПЕХ" in Fake.seen[-1]["messages"][1]["content"]) == ok


def test_companion_only_by_name():
    g = Game().server()
    g.lua.globals().person(AST, "Астарион", 1, True, "S_Player_Astarion")
    reply()
    g.speak("Эй, ты кто?")
    assert g.turn()[0]["npc"]["id"] == GOB
    reply("Да, милый?")
    g.speak("А ты что скажешь, АСТАРИОНА не спрашивали?")
    assert g.turn()[0]["npc"]["id"] == AST


def test_comments_on_death():
    g = Game().server()
    reply(), g.speak("Привет"), g.turn()
    g.lua.globals().person(STORY, "Крестьянин", 6, None, None)
    reply("Ты зачем его?!", 1)
    g.lua.globals().listeners.KilledBy("X_" + STORY, HERO, "H_" + HERO, 0)
    r = g.turn()[0]
    assert r["kind"] == "event" and "Тав убивает: Крестьянин" in r["events"][0]
    assert g.said()[-1]["text"] == "Ты зачем его?!"


def test_whisper_and_dialog_ignored():
    g = Game().server()
    g.speak("Тихо...", loud="whisper")
    assert g.turn() == []
    g.lua.execute("Osi.IsSpeakerReserved = function() return 1 end")
    g.speak("Привет")
    assert g.turn() == []


def test_bad_ai_answers():
    g = Game().server()
    Fake.codes[:] = [429]
    Fake.replies.append("не json")
    reply("Живой")
    g.speak("Привет")
    g.turn()
    assert g.said()[0]["text"] == "Живой"
    Fake.codes[:] = [401]
    g.speak("Привет")
    g.turn()
    assert g.said() == [] and "неверный API-ключ" in list(g.lua.globals().logs.values())[-1]
    Fake.replies.append({"say": None, "severity": "много", "check": "да", "line": "x"})
    g.speak("Ну?")
    g.turn()
    assert g.said()[0]["text"] == "..."


def test_client_forwards_and_mutes():
    g = Game()
    out = common.Outbox(g.dir / "mic.json")
    g.lua.execute("Ext.IMGUI = {NewWindow = function() error('нет') end}; Ext.Utils.PrintError = function() end")
    g.lua.execute((LUA / "BootstrapClient.lua").read_text("utf-8"))
    g.lua.globals().advance(300)
    out.send({"text": "раз"})
    g.lua.globals().advance(300)
    assert [x["text"] for x in g.said()] == ["раз"]
    g.lua.globals().subs.KeyInput(g.lua.table_from({"Key": "F9", "Event": "KeyDown"}))
    out.send({"text": "два"})
    g.lua.globals().advance(300)
    assert [x.get("text") for x in g.said()] == [None]
    say = common.Inbox(g.dir / "say.json")
    say.poll()
    g.lua.globals().Channels.Say.h(g.lua.table_from({"kind": "npc", "text": "Ку", "name": "Г"}))
    assert say.poll()[0]["text"] == "Ку"


def test_segmenter():
    rng = np.random.default_rng(0)
    quiet = lambda s: rng.normal(0, .001, int(s * 16000)).astype("float32")
    loud = lambda s: rng.normal(0, .1, int(s * 16000)).astype("float32")
    seg = voice.Segmenter(1.5)
    x = np.concatenate([quiet(1), loud(1), quiet(.8), loud(1), quiet(2), loud(.15), quiet(2)])
    got = [r for i in range(0, len(x) - 480, 480) if (r := seg.feed(x[i:i + 480])) is not None]
    phrases = [r for r in got if not isinstance(r, str)]
    assert len(phrases) == 1 and 4 < len(phrases[0]) / 16000 < 5 and got[-1] == "cancel"


def test_pak_readable():
    p = Path(tempfile.mkdtemp()) / "d" / "x.pak"
    build.build_pak(ROOT / "mod", p)
    d = p.read_bytes()
    assert d[:4] == b"LSPK"
    ver, off, size = struct.unpack_from("<IQI", d, 4)
    n, c = struct.unpack_from("<II", d, off)
    assert ver == 18 and off + size == len(d)
    table = lz4.block.decompress(d[off + 8:off + 8 + c], uncompressed_size=n * 272)
    names = {}
    for i in range(n):
        name, lo, hi, part, fl, sz, un = struct.unpack_from("<256sIHBBII", table, i * 272)
        names[name.rstrip(b"\0").decode()] = d[lo:lo + sz]
    assert names["Mods/LivingDnD/meta.lsx"] == (ROOT / "mod/Mods/LivingDnD/meta.lsx").read_bytes() and n == 5
