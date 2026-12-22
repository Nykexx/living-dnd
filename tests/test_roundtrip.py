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
  Osiris = {RegisterListener = function(n, a, w, f)
    local old = listeners[n]
    listeners[n] = old and function(...) old(...); f(...) end or f
  end},
  RegisterConsoleCommand = function(n, f) commands[n] = f end,
  Entity = {}, Stats = {Get = function(id) return {XPReward = "xp"} end},
  StaticData = {Get = function() return {PerLevelRewards = {40, 75, 120}} end},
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
attitudes = {}; gold = 500; xp = {}; moves = {}
function person(g, name, x, player, tpl, enemy, faction)
  people[g] = {enemy = enemy, faction = faction or name, name = name, player = player, dead = 0, combat = 0,
    e = {Data = {StatsId = "s"}, CreateComponent = function(self, n) self[n] = {} end, Uuid = {EntityUuid = g}, Transform = {Transform = {Translate = {x, 0, 0}}}, ServerCharacter = {Template = {Name = tpl or "GOB_X"}}}}
end
people.armor = {name = "Кольчуга"}
local function P(g) return people[string.sub(g, -36)] end
Ext.Entity.Get = function(g) return P(g).e end
Ext.Entity.GetAllEntitiesWithComponent = function() local o = {}; for _, p in pairs(people) do if p.e then table.insert(o, p.e) end end; return o end
users = {}
Osi = setmetatable({
  GetDisplayName = function(g) return g end, ResolveTranslatedString = function(g) return P(g).name end,
  GetCurrentCharacter = function(u) return "Hero_" .. users[u] end, GetReservedUserID = function() return 65537 end,
  IsDead = function(g) return P(g).dead end, IsPlayer = function(g) return P(g).player and 1 or 0 end,
  IsCharacter = function() return 1 end, IsOnStage = function() return 1 end, HasLineOfSight = function() return 1 end,
  IsInCombat = function(g) return P(g).combat end, GetHitpointsPercentage = function() return 100.0 end,
  GetRace = function(g) return P(g).race or "Human" end,
  GetArmourSet = function() return 0 end, GetEquippedItem = function(g) if not P(g).naked then return "armor" end end,
  GetPosition = function(g) return table.unpack(P(g).e.Transform.Transform.Translate) end,
  TeleportToPosition = function(g, x, y, z) P(g).e.Transform.Transform.Translate = {x, y, z} end, GetGender = function() return "Male" end, GetLevel = function() return 1 end, GetRegion = function() return "WLD_Main_A" end,
  GetDistanceTo = function(a, b) return math.abs(P(a).e.Transform.Transform.Translate[1] - P(b).e.Transform.Transform.Translate[1]) end,
  Random = function() return die - 1 end, CalculatePassiveSkill = function() return 13 end,
  GetAbility = function(g, a) return (P(g).abilities or {})[a] or 10 end,
  HasActiveStatus = function(g, st) return st == "KNOCKED_OUT" and P(g).out and 1 or 0 end,
  HasActiveStatusWithGroup = function(g, gr) return gr == "SG_Sleeping" and P(g).asleep and 1 or 0 end,
  GetHostCharacter = function() return users[65537] end,
  SetRelationTemporaryHostile = function(a, b) table.insert(calls, {"hostile", a, b}) end,
  EnterCombat = function(a, b) P(a).combat = 1; table.insert(calls, {"combat", a, b}) end,
  CombatGetGuidFor = function(g) return P(g).combat == 1 and "fight" or nil end, GetFaction = function(g) return P(g).faction end,
  IsEnemy = function(g) return P(g).enemy and 1 or 0 end, LeaveCombat = function(g) P(g).combat = 0 end,
  SetCanJoinCombat = function(g, v) P(g).can = v end,
  AddAttitudeTowardsPlayer = function(g, c, d) attitudes[g .. c] = (attitudes[g .. c] or 0) + d end,
  GetAttitudeTowardsPlayer = function(g, c) return attitudes[g .. c] or 0 end,
  UserGetGold = function() return gold end, UserAddGold = function(_, n) gold = gold + n end, PartyAddGold = function(_, n) gold = gold + n end,
  ItemGetGoldValue = function() return 100 end, ApplyStatus = function(g, s) table.insert(calls, {"status", g, s}) end,
  AddExplorationExperience = function(c, n) xp[c] = (xp[c] or 0) + n end,
  DB_Players = {Get = function() local o = {}; for g, p in pairs(people) do if p.player then table.insert(o, {"H_" .. g}) end end return o end},
  CharacterMoveTo = function(a, b) table.insert(moves, {a, b}) end, LookAtEntity = function() end,
}, {__index = function(_, k) if k:sub(1, 2) == "Is" or k == "CanTrade" then return function() return 0 end end error("нет Osi." .. k) end})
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
        Fake.replies.clear(), Fake.codes.clear()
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
        url = f"http://127.0.0.1:{server.server_port}/"
        cfg = {**common.DEFAULTS, "providers": [{"name": n, "api_key": "k", "model": n, "url": url} for n in ("A", "B")]}
        self.brain = Brain(cfg)
        self.out, self.inp = common.Outbox(self.dir / "res.json"), common.Inbox(self.dir / "req.json")
        self.inp.poll()

    def server(self, economy=False, rare=0):
        self.lua.globals().users[65537] = HERO
        self.lua.globals().users[131073] = PAL
        for g, n, x, pl, t in [(HERO, "Тав", 0, True, None), (PAL, "Лия", 1, True, None), (GOB, "Гоблин Брак", 5, None, None)]:
            self.lua.globals().person(g, n, x, pl, t)
        self.lua.execute((LUA / "BootstrapServer.lua").read_text("utf-8"))
        self.lua.globals().subs.SessionLoaded()
        self.lua.globals().Vars().economy = economy
        self.lua.globals().Vars().rare = rare
        return self

    def no_hails(self, guid):
        for h in (HERO, PAL):
            self.lua.execute(f'local s = StateOf("{guid}"); s.noticed = s.noticed or {{}}; s.noticed["hail{h}"] = true')

    def add(self, guid, name, x, player=None, tpl=None, enemy=None, faction=None):
        self.lua.globals().person(guid, name, x, player, tpl, enemy, faction)

    def fire(self, event, *args):
        self.lua.globals().listeners[event](*args)

    def info(self):
        return " | ".join(str(m.get("text") or m.get("roll")) for m in self.said())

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
    assert g.turn()[0]["key"] == GOB
    reply("Да, милый?")
    g.speak("А ты что скажешь, Астарен?")
    assert g.turn()[0]["key"] == AST


def test_comments_on_death():
    g = Game().server()
    reply(), g.speak("Привет"), g.turn()
    g.lua.globals().person(STORY, "Крестьянин", 6, None, None)
    reply("Ты зачем его?!", 1)
    g.lua.globals().listeners.KilledBy("X_" + STORY, HERO, "H_" + HERO, 0)
    r = g.turn()[0]
    assert r["kind"] == "event" and "Тав убивает: Крестьянин" in r["events"][0]
    assert any("убивает: Крестьянин" in f for f in r["facts"])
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
    assert Fake.seen[-1]["model"] == "B"  # у первого сервиса кончился лимит
    for p in g.brain.providers:
        p["until"] = 0
    Fake.codes[:] = [401, 402]
    g.speak("Привет")
    g.turn()
    assert "A: неверный API-ключ; B: нужна оплата" in g.info()
    for p in g.brain.providers:
        p["until"] = 0
    Fake.replies.append({"say": None, "severity": "много", "check": "да", "line": "x"})
    g.speak("Ну?")
    g.turn()
    assert g.said()[0]["text"] == "Хм."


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
    assert names["Mods/LivingDnD/meta.lsx"] == (ROOT / "mod/Mods/LivingDnD/meta.lsx").read_bytes() and n == 15


GOB2, BOSS = "20000000-0000-0000-0000-000000000003", "20000000-0000-0000-0000-000000000004"


def check(dc=10, skill="Intimidation"):
    Fake.replies.append({"say": "", "check": {"skill": skill, "dc": dc, "goal": "разойтись"}, "line": 1})


def camp(boss=False):
    g = Game().server()
    g.add(GOB, "Гоблин Брак", 5, enemy=True, faction="gob")
    g.add(GOB2, "Гоблин Зург", 7, tpl="S_GOB_Guard", enemy=True, faction="gob")
    if boss:
        g.add(BOSS, "Рагзлин", 9, tpl="S_GOB_DrorRagzlin_Ragzlin", enemy=True, faction="gob")
    return g


def test_peace_ends_fight_and_gives_same_xp_once():
    g = camp(boss=True)
    for x in (GOB, GOB2, BOSS):
        g.lua.globals().people[x].combat = 1
    g.lua.globals().die = 18
    check(), reply("Ладно, ладно!", action={"type": "truce"})
    g.speak("Бросайте оружие, или Абсолют сожжёт вас"), g.turn(), g.turn()
    p = g.lua.globals().people
    assert (p[GOB].combat, p[GOB2].combat, p[BOSS].combat) == (0, 0, 1)
    assert dict(g.lua.globals().xp) == {HERO: 80, PAL: 80}  # 40 за каждого, босс дерётся
    assert "+80 опыта" in g.info()
    g.lua.globals().Truce(GOB, HERO)
    assert g.lua.globals().xp[HERO] == 80
    g.fire("AttackedBy", "G_" + GOB, "H_" + HERO, HERO, "Fire", 1, "", 0)
    assert g.fights()[-1] == ["combat", GOB, HERO] and p[GOB].can == 1


def test_peace_before_fight():
    g = camp()
    g.lua.globals().die = 18
    check(), reply("Проходи.", action={"type": "truce"})
    g.speak("Мы свои, от Минтары"), g.turn(), g.turn()
    assert g.lua.globals().xp[PAL] == 80 and g.lua.globals().people[GOB2].can == 0


def test_failed_check_gives_nothing():
    g = camp()
    g.lua.globals().die = 2
    check(), reply("Враньё!", 1, action={"type": "truce"})
    g.speak("Мы свои"), g.turn(), g.turn()
    assert dict(g.lua.globals().xp) == {} and not g.lua.globals().people[GOB].can


def test_boss_cannot_be_talked_down():
    g = Game().server()
    g.lua.globals().people[GOB] = None
    g.add(BOSS, "Рагзлин", 4, tpl="S_GOB_DrorRagzlin_Ragzlin", enemy=True)
    g.lua.globals().people[BOSS].combat = 1
    g.lua.globals().die = 20
    check(), reply("Ха!", action={"type": "truce"})
    g.speak("Сдавайся"), g.turn()
    assert g.turn()[0]["allowed"] == ["weaken"] and g.lua.globals().people[BOSS].combat == 1


def test_calming_hot_npc_gives_xp():
    g = Game().server()
    reply("Следи за языком!", 2), g.speak("Урод"), g.turn()
    g.lua.globals().die = 18
    check(), reply("Ладно, прощаю", -1), g.speak("Уйди с дороги, или пожалеешь"), g.turn(), g.turn()
    assert g.fights() == [] and g.lua.globals().xp[HERO] == 40


def test_players_chat_is_ignored():
    g = Game().server()
    Fake.replies.append({"ignore": True, "say": ""})
    g.speak("Лия, у тебя зелья остались?"), g.turn()
    assert g.said() == []


def test_npc_answers_when_party_never_shuts_up():
    g = Game().server()
    g.speak("Эй, гоблин!")
    reqs = []
    for _ in range(8):
        g.speak(speaking=True, user=131072)
        reqs += [1 for _ in g.inp.poll()]
        g.lua.globals().advance(2000)
    assert len(g.inp.poll()) + len(reqs) == 1


def spy_game():
    g = Game().server()
    g.add(GOB, "Гоблин Брак", 9, enemy=True, faction="gob")
    g.add(GOB2, "Гоблин Зург", 25, enemy=True, faction="gob")
    Fake.replies.append({"say": "Ага...", "action": {"type": "report"}, "remember": "ночью нападут на лагерь"})
    g.speak("Ночью перережем весь лагерь")
    r = g.turn(13000)
    assert r[0]["kind"] == "overheard" and r[0]["allowed"] == ["report"]
    assert list(g.lua.globals().moves[1].values()) == [GOB, GOB2]
    return g


def test_spy_reports_and_raises_dc():
    g = spy_game()
    g.lua.globals().advance(21000)
    assert "предупредил своих" in g.info()
    g.add(HERO, "Тав", 22, True)
    check(10), reply()
    g.speak("Мы мирные торговцы"), g.turn()
    assert "СЛ 14" in g.info()
    assert "ночью нападут на лагерь" in g.turn()[0]["facts"][0]


def test_spy_can_be_stopped():
    g = spy_game()
    g.lua.globals().people[GOB].dead = 1
    g.lua.globals().advance(21000)
    assert "предупредил" not in g.info()


def test_trader_prices_memory_theft_and_gifts():
    g = Game().server()
    g.lua.execute("Osi.CanTrade = function() return 1 end")
    item = "30000000-0000-0000-0000-000000000001"
    g.add(item, "Меч", 0)
    key = GOB + HERO
    g.lua.globals().Osi.IsCharacter = g.lua.eval('function(x) return x:sub(1, 1) == "3" and 0 or 1 end')
    g.fire("RequestTrade", HERO, GOB, 0, "")
    g.fire("MovedFromTo", item, GOB, HERO, 1)
    g.lua.globals().gold = 380
    g.fire("TradeEnds", HERO, GOB)
    assert g.lua.globals().attitudes[key] == 8
    reply(), g.speak("Привет")
    r = g.turn()[0]
    assert r["trade"]["spent"] == 120 and r["trade"]["items"] == ["продал герою: Меч"] and r["npc"]["attitude"] == 1
    g.fire("MovedFromTo", item, HERO, GOB, 0)
    assert g.lua.globals().attitudes[key] == 24
    assert g.lua.globals().attitudes[GOB + PAL] is None  # у второго игрока свои отношения


def test_crime_spoils_attitude():
    g = Game().server()
    g.lua.globals().Ext.Entity.Get = g.lua.eval("function(x) return people[x] and people[x].e end")
    none = "NULL_00000000-0000-0000-0000-000000000000"
    g.fire("CrimeIsRegistered", GOB, "Steal", 1, none, HERO, none, none, none)
    assert g.lua.globals().attitudes[GOB + HERO] == -24


def test_haggle_discount_and_bribe():
    g = Game().server()
    g.lua.execute("Osi.CanTrade = function() return 1 end")
    g.lua.globals().die = 18
    check(skill="Persuasion"), reply("Ладно, уступлю", action={"type": "discount", "amount": 90})
    g.speak("Скинь цену постоянному клиенту"), g.turn(), g.turn()
    g.fire("RequestTrade", HERO, GOB, 0, "")
    g.lua.globals().gold = 400
    g.fire("TradeEnds", HERO, GOB)
    assert g.lua.globals().gold == 425  # не больше 25%
    reply("Другой разговор", action={"type": "bribe", "amount": 100})
    g.speak("Держи сотню"), g.turn()
    assert g.lua.globals().gold == 425
    g.lua.globals().Channels.Speech.h(g.lua.table_from({"confirm": True}), 65536)
    g.lua.globals().advance(500)
    assert g.lua.globals().gold == 325


def test_corpse_investigation():
    g = Game().server()
    g.no_hails(GOB)
    g.add(STORY, "Крестьянин", 60)
    g.lua.globals().people[HERO].e.Transform.Transform.Translate[1] = 60
    g.fire("KilledBy", STORY, HERO, HERO, 0)
    g.lua.globals().people[STORY].dead = 1
    g.lua.globals().advance(30000)
    assert g.inp.poll() == []
    g.add(GOB, "Стражник", 62)
    reply("Кто это сделал?!")
    r = g.turn(5000)[0]
    assert r["kind"] == "event" and r["case"]["victim"] == "Крестьянин" and not any("Тав" in f for f in r["facts"])
    reply("Это ты!", 1, action={"type": "accuse"})
    g.speak("Да я его и зарезал, ха")
    r = g.turn()[0]
    assert {"accuse", "clear"} <= set(r["allowed"])
    assert "обвиняет Тав" in g.info()


def test_master_check_status_quest_and_journal():
    g = Game().server()
    g.lua.globals().die = 18
    g.fire("CastedSpell", HERO, "Projectile_FireBolt", "", "", 0)
    check(skill="Athletics")
    reply("Плита поддаётся.", status={"id": "BLESS", "turns": 9},
          quest={"type": "kill", "count": 1, "title": "Убей крысу", "reward": 9999})
    g.speak("Мастер, я поднимаю плиту"), g.turn()
    r = g.turn()[0]
    assert r["kind"] == "master_outcome" and "Projectile_FireBolt" in r["journal"]["recent"][0]
    assert ["status", HERO, "BLESS"] in g.fights()
    g.add(STORY, "Крыса", 60)
    g.fire("KilledBy", STORY, HERO, HERO, 0)
    assert g.lua.globals().gold == 540 and "Получено 40 зм" in g.info()


def test_lore_hidden_until_act():
    lore = __import__("brain").load_lore()
    act = lambda r: " ".join(__import__("brain").lore_for(lore, "S_GOB_Ketheric_01", r)[1])
    assert "Миркула" not in act("WLD_Main_A") and "Миркула" in act("SCL_Main_A")
    assert __import__("brain").lore_for(lore, "GOB_Gutter", "WLD_Main_A") == (None, [])


def test_save_is_plain_json_and_bounded():
    g = Game().server()
    for i in range(400):
        g.lua.globals().AddFact(f"{i:08d}-0000-0000-0000-000000000000", "ф" * 500)
        g.fire("CastedSpell", HERO, f"spell{i}", "", "", 0)
    v = to_py(g.lua.globals().PersistentVars)
    assert len(v["npc"]) <= 151 and len(v["journal"][HERO]["log"]) == 100 and v["journal"][HERO]["counts"]["Заклинания и приёмы"] == 400
    json.dumps(v)


def test_npc_sees_heroes():
    g = Game().server()
    reply()
    g.lua.globals().Channels.Speech.h(g.lua.table_from({"text": "Здорово!", "look": "толстый, усатый"}), 65536)
    h = g.turn()[0]["heroes"]  # класса и бороды в имитации нет, это не должно мешать
    assert h[0]["name"] == "Тав" and h[0]["race"] == "Human" and h[0]["about"] == "толстый, усатый" and len(h) == 1
    prompt = Fake.seen[-1]["messages"][1]["content"]
    assert "Повод для шутки: Тав: " in prompt and any(t in prompt for t in __import__("brain").TEMPERS)


def test_hero_class_and_beard():
    g = Game().server()
    g.lua.execute("""
      local e = people["%s"].e
      e.Classes = {Classes = {{ClassUUID = "c"}}}
      e.CharacterCreationStats = {BodyShape = 1}
      e.CharacterCreationAppearance = {Visuals = {"b"}}
      Ext.StaticData.Get = function(id, t)
        if t == "ClassDescription" then return {DisplayName = {Get = function() return "Бард" end}} end
        return {SlotName = "Beard"}
      end""" % HERO)
    h = to_py(g.lua.globals().HeroLook(HERO))
    assert h["class"] == "Бард" and h["beard"] and h["muscular"]


def test_race_bias_moves_prices():
    g = Game().server()
    p = g.lua.globals().people
    p[GOB].race, p[HERO].race, p[PAL].race = "Dwarf", "Lightfoot_Halfling", "HalfElf_Drow"
    reply(), g.speak("Здорово, земляк"), g.speak("Привет", user=131072), g.turn()
    a = g.lua.globals().attitudes
    assert (a[GOB + HERO], a[GOB + PAL]) == (16, None)
    bias = g.lua.globals().RaceBias
    assert bias("dwarf", "elf") == -1 and bias("human", "drow") == -2 and bias("gnome", "halfling") == 2


def guard_game(cell=True, tpl="DEN_Guard"):
    g = Game().server()
    if cell:
        x = g.lua.globals().people[PAL].e.Transform.Transform.Translate
        x[1] = 80
        g.lua.globals().MarkCell(PAL)
    g.add(GOB, "Стражник Олаф", 3, tpl=tpl)
    g.no_hails(GOB)
    g.lua.globals().people[HERO].naked = True
    reply("Ты где штаны потерял?!", 1)
    r = g.turn(7000)
    assert "без одежды" in r[0]["what"] and r[0]["heroes"][0]["naked"] and "arrest" in r[0]["allowed"]
    reply("Пошли в кутузку!", 1, action={"type": "arrest"})
    g.speak("Отвали"), g.turn()
    assert "арестован" in g.info()
    return g


def test_naked_arrest_jail_and_term():
    g = guard_game()
    g.lua.globals().advance(32000)
    assert "под стражей" in g.info() and g.lua.globals().PersistentVars.jail[HERO]
    g.lua.globals().people[HERO].naked = None
    g.lua.globals().advance(185000)
    assert "срок отбыт" in g.info() and not g.lua.globals().PersistentVars.jail[HERO]


def test_marked_cell_fine_and_return():
    g = guard_game()
    g.lua.globals().advance(32000)
    pos = lambda: g.lua.globals().people[HERO].e.Transform.Transform.Translate[1]
    assert pos() == 80
    g.lua.globals().Channels.Speech.h(g.lua.table_from({"confirm": True}), 65536)
    g.lua.globals().advance(500)
    assert pos() == 0 and g.lua.globals().gold == 475 and "штраф уплачен" in g.info()


def test_escape_makes_wanted_and_master_can_free():
    g = guard_game()
    g.lua.globals().advance(45000)
    g.lua.globals().people[HERO].e.Transform.Transform.Translate[1] = 20
    g.lua.globals().advance(3000)
    assert "в бегах" in g.info() and g.lua.globals().PersistentVars.wanted[HERO]
    g = guard_game()
    g.lua.globals().people[HERO].naked = None
    g.lua.globals().advance(45000)
    g.lua.globals().die = 18
    check(skill="SleightOfHand"), reply("Замок щёлкает.", escape=True)
    g.speak("Мастер, вскрываю замок"), g.turn(), g.turn(), g.turn()
    assert "удачный побег" in g.info() and not g.lua.globals().PersistentVars.jail[HERO]


CHILD_TAG = """
  Ext.StaticData.GetAll = function() return {"c", "x"} end
  Ext.StaticData.Get = function(id) return {Name = id == "c" and "CHILD" or "HUMAN"} end
  people["%s"].e.Tag = {Tags = {"%s"}}"""


def test_romance_grows_and_fades_to_black():
    g = Game().server()
    g.lua.execute(CHILD_TAG % (GOB, "x"))
    g.lua.globals().die = 18
    for _ in range(3):
        reply("Хм, а ты ничего", -1, action={"type": "flirt", "amount": 2}), g.speak("Угостить вином?")
        assert "night" not in g.turn()[0]["allowed"]
    check(skill="Persuasion"), reply("Пойдём наверх", action={"type": "night"})
    g.speak("Проведём вечер вместе?"), g.turn()
    assert "night" in g.turn()[0]["allowed"]
    assert any(m["kind"] == "master" for m in g.said())


def test_romance_never_by_threat_after_refusals_or_with_children():
    g = Game().server()
    g.lua.globals().die = 18
    reply(), g.speak("Привет")
    assert "flirt" not in g.turn()[0]["allowed"]  # тег ребёнка не найден: романы выключены
    g = Game().server()
    g.lua.execute(CHILD_TAG % (GOB, "c"))
    reply("Отстань", action={"type": "flirt", "amount": 2}), g.speak("Привет, красавица")
    assert "flirt" not in g.turn()[0]["allowed"] and not g.lua.globals().PersistentVars.npc[GOB].love
    g = Game().server()
    g.lua.execute(CHILD_TAG % (GOB, "x"))
    g.lua.globals().LoveOf(GOB, HERO).points = 9
    check(skill="Intimidation"), reply("Нет!", action={"type": "night"})
    g.speak("Пойдёшь со мной, или пожалеешь"), g.turn()
    assert "night" not in g.turn()[0]["allowed"]
    for _ in range(2):
        reply("Нет.", action={"type": "flirt", "amount": -2}), g.speak("Ну давай"), g.turn()
    reply(), g.speak("А теперь?")
    assert "flirt" not in g.turn()[0]["allowed"]


def test_stranger_hails_once():
    g = Game().server()
    for i in range(3):
        reply("Эй, куда прёте?")
    first = g.turn(7000)
    assert first[0]["kind"] == "event" and "окликает" in first[0]["what"]
    assert len(g.turn(130000)) <= 1 and g.turn(130000) == []  # по разу на каждого героя


def test_no_cell_means_fine_or_fight():
    g = guard_game(cell=False)
    g.lua.globals().advance(32000)
    assert g.fights()[-1] == ["combat", GOB, HERO] and not g.lua.globals().PersistentVars.jail[HERO]
    g = guard_game(cell=False)
    g.lua.globals().Channels.Speech.h(g.lua.table_from({"confirm": True}), 65536)
    g.lua.globals().advance(32000)
    assert g.fights() == [] and g.lua.globals().gold == 475


def test_story_guard_sends_ordinary_one():
    g = guard_game(cell=False, tpl="S_DEN_Guard")
    g.add(GOB2, "Стражник Пек", 8, tpl="DEN_Guard_B")
    g.lua.globals().advance(32000)
    assert g.fights()[-1] == ["combat", GOB2, HERO]


def test_thinking_is_off_and_dropped_only_on_400():
    import brain
    g = Game().server()
    host = "127.0.0.1"
    brain.THINKING_OFF[host] = {"thinking": {"type": "disabled"}}
    try:
        n = len(Fake.seen)
        Fake.codes[:] = [400, 400]
        reply("Ну?"), g.speak("Привет"), g.turn()
        sent = Fake.seen[n:]
        assert [("response_format" in b, "thinking" in b) for b in sent] == [(True, True), (False, True), (False, False)]
        assert g.said()[0]["text"] == "Ну?" and g.brain.used["calls"] == 1
    finally:
        del brain.THINKING_OFF[host]


def test_economy_barks_without_ai():
    g = Game().server(economy=True)
    g.lua.globals().people[HERO].race = "Dwarf"
    g.lua.globals().Vars().looks[HERO] = "Жирный, усатый"
    g.lua.globals().Vars().looks[PAL] = "Жирный, усатый"
    seen = set()
    for i in range(12):
        g.lua.globals().StateOf(GOB).noticed = None
        g.lua.globals().die = i
        assert g.turn(100000) == []
        seen |= {m["text"] for m in g.said() if m["kind"] == "npc"}
    assert seen and all("%s" not in t for t in seen)
    assert any("жирный" in t.lower() or "усатый" in t.lower() for t in seen), seen


def test_economy_reply_to_hail_goes_to_ai_and_chatter_does_not():
    g = Game().server(economy=True)
    g.speak("Пойдём потом направо, там сундук"), g.speak("Угу, полечи меня", user=131072)
    assert g.turn() == []
    g.turn(7000)
    reply("А ты чего хотел?"), g.speak("Чё сказал?")
    r = g.turn()
    assert len(r) == 1 and any("Гоблин Брак:" in t for t in r[0]["turns"])
    reply("Дорого!"), g.speak("А если скидку?")  # разговор уже идёт, приветствие не нужно
    assert len(g.turn()) == 1
    g.lua.globals().advance(70000)
    g.speak("Направо или налево?")
    assert g.turn() == []
    reply(), g.speak("Здравствуйте, хозяин")
    assert len(g.turn()) == 1


def test_economy_guard_arrests_naked_without_ai():
    g = Game().server(economy=True)
    g.add(GOB, "Стражник Олаф", 3, tpl="DEN_Guard")
    g.lua.globals().people[HERO].naked = True
    assert g.turn(7000) == [] and "арестован" in g.info()


def test_per_minute_limit_switches_provider():
    g = Game()
    a, b = g.brain.providers
    a["per_minute"] = 2
    for _ in range(3):
        reply()
        g.brain.think("s", "u")
    assert [m["model"] for m in Fake.seen[-3:]] == ["A", "A", "B"]


def test_economy_race_word_opens_talk():
    g = Game().server(economy=True)
    g.no_hails(GOB)
    g.lua.globals().people[GOB].name, g.lua.globals().people[GOB].race = "Олаф", "Dwarf"
    g.speak("Тут где-то гоблин прятался")
    assert g.turn() == []
    reply("Кто карлик?!"), g.speak("Карлик, посторонись")
    assert len(g.turn()) == 1


def test_economy_friends_tease_too():
    g = Game().server(economy=True)
    L = g.lua.globals()
    L.people[HERO].race = "Dwarf"
    L.AddFact(GOB, "Знает Тава")
    got = set()
    for i in range(20):
        L.die = i + 1
        got.add(L.NickFor(GOB, HERO))
    assert "Тав" in got and "карлик" in got


def test_economy_was_that_for_me():
    g = Game().server(economy=True)
    g.turn(7000)
    g.lua.globals().advance(12000)
    reply("Тебе, тебе!"), g.speak("Ты это мне сказал?")
    assert len(g.turn()) == 1


def test_one_trait_at_a_time():
    g = Game()
    hero = {"name": "Тав", "about": "жирный, усатый", "race": "Dwarf", "hair": "Розовый", "hp": 50}
    seen = set()
    for _ in range(60):
        shown, tease = g.brain.looks({"npc": {"name": "Олаф"}, "heroes": [hero]})
        assert len(set(shown[0]) - {"name", "hp"}) == 1
        seen.add(tease)
    assert len(seen) == 4
    met = [g.brain.looks({"npc": {"name": "Олаф"}, "heroes": [hero], "turns": ["Олаф: Чего?"]})[1] for _ in range(100)]
    assert sum(t.startswith("слова") for t in met) > 50
    assert g.brain.looks({"npc": {"name": "Олаф"}, "heroes": [hero], "romance": {"points": 2}})[0][0]["hair"] == "Розовый"


def test_action_without_words_gets_a_line():
    g = Game().server()
    reply("", action={"type": "alarm"}), g.speak("Щас всех порешу")
    g.turn()
    assert "Эй, все сюда!" in g.info()


def master(target="Гоблин Брак", say="Ты хватаешь его за шиворот.", check=None, **k):
    Fake.replies.append({"say": say, "target": target, "check": check, **k})


FORCE = {"skill": "Intimidation", "ability": "Strength", "dc": 15, "goal": "сознаться"}


def test_intimidation_through_strength():
    g = Game().server(economy=True)
    L = g.lua.globals()
    g.no_hails(GOB)
    L.people[HERO].abilities = g.lua.table_from({"Strength": 18, "Charisma": 8})
    L.die = 10
    master(check=FORCE, violent=True), reply("Пусти! Скажу, всё скажу!")
    g.speak("Мастер, я приподнимаю его за шиворот")
    L.advance(1000)
    g.speak("и говорю: ты кого обмануть пытаешься?")
    r = g.turn() + g.turn()
    assert "шиворот и говорю" in r[0]["text"] and r[0]["targets"][0]["name"] == "Гоблин Брак"
    assert r[1]["kind"] == "outcome" and r[1]["success"] and r[1]["lines"][0]["deed"]
    said = g.said()
    assert [m["kind"] for m in said] == ["master", "roll", "npc"]
    assert "Запугивание (Сила): 10 + 8 = 18" in said[1]["roll"]  # 3 - (-1) + 4
    assert L.PersistentVars.npc[GOB].att[HERO] == -3 and g.fights() == []


def test_wake_and_interrogate_captive():
    g = Game().server(economy=True)
    L = g.lua.globals()
    L.people[GOB].out, L.people[GOB].enemy = True, True
    g.speak("Здравствуй, гоблин")
    assert g.turn(7000) == []  # без сознания не слышит и не кричит
    L.die = 2
    master(check=FORCE, violent=True), reply("Пошёл ты!", 3, immediate=True, action={"type": "truce"})
    g.speak("Мастер, я его бужу и начинаю пытать"), g.turn()
    r = g.turn()
    assert r[0]["npc"]["captive"] and r[0]["allowed"] == [] and g.fights() == []
    reply("Воды..."), g.speak("Говори, гоблин")
    assert len(g.turn()) == 1  # очнулся и теперь слышит обычную речь
    L.people[GOB].out = None
    L.advance(6000)
    assert not L.PersistentVars.roused[GOB]


def test_violence_is_witnessed_and_children_are_safe():
    g = Game().server(economy=True)
    L = g.lua.globals()
    g.add(GOB2, "Стражник Пек", 8, tpl="DEN_Guard")
    master(violent=True), reply("Помогите!")
    g.speak("Мастер, бью его о стену"), g.turn(), g.turn()
    assert L.PersistentVars.wanted[HERO] and L.PersistentVars.npc[GOB2].att[HERO] == -1
    g = Game().server(economy=True)
    g.lua.execute(CHILD_TAG % (GOB, "c"))
    master(check=FORCE, violent=True), g.speak("Мастер, трясу его"), g.turn()
    assert g.turn() == [] and "Детей" in g.info()


def test_master_asks_to_roleplay():
    g = Game().server(economy=True)
    g.speak("Мастер, запугиваю через силу")
    assert g.turn() == [] and "Отыграй" in g.info()
    master(check=FORCE), reply("Понял, понял!"), g.speak("хватаю его за ворот и рычу в лицо")
    r = g.turn()
    assert r[0]["kind"] == "master" and "через силу: хватаю" in r[0]["text"]


def talkers(g):
    return [m["name"] for m in g.said() if m["kind"] == "npc"]


def crowd():
    g = Game().server(economy=True)
    g.lua.globals().people[GOB].name = "Борк"
    g.add(GOB2, "Олаф", 7)
    g.no_hails(GOB), g.no_hails(GOB2)
    return g


def test_whole_party_shares_one_dialogue():
    g = crowd()
    reply("Чего вам, толпа?")
    g.speak("Здравствуй, хозяин"), g.speak("Привет, любезный", user=131072)
    r = g.turn()
    assert len(r) == 1 and len(r[0]["lines"]) == 2 and len(r[0]["heroes"]) == 2
    reply("Дорого"), g.speak("А скидку дашь?", user=131072)  # второй игрок вступает без приветствия
    assert [x["key"] for x in g.turn()] == [GOB] and g.turn(30000) == []


def test_other_npc_waits_in_queue():
    g = crowd()
    reply("Ну?"), reply("А меня чего зовёшь?")
    g.speak("Борк, что продаёшь?")
    g.lua.globals().advance(300)
    g.speak("Олаф, а ты кто?", user=131072)
    a = g.turn()
    assert [x["key"] for x in a] == [GOB] and "Олаф ответит следом" in g.info()
    b = g.turn()
    assert [x["key"] for x in b] == [GOB2] and talkers(g) == ["Олаф"]
    reply("Да"), g.speak("Правда?")  # разговор перешёл к Олафу для всех
    assert [x["key"] for x in g.turn()] == [GOB2]


def test_far_player_waits_for_a_pause():
    g = crowd()
    L = g.lua.globals()
    L.people[PAL].e.Transform.Transform.Translate[1] = 40
    L.people[GOB2].e.Transform.Transform.Translate[1] = 42
    reply("Ну?"), g.speak("Здравствуй, хозяин"), g.turn()
    g.speak("Привет, стражник", user=131072)
    assert g.turn() == []
    reply("Чего?")
    assert [x["key"] for x in g.turn(15000)] == [GOB2]


def test_nobody_butts_in_during_talk_or_game_dialogue():
    g = Game().server(economy=True)
    g.add(GOB2, "Олаф", 4)
    g.no_hails(GOB)
    reply("Ну?"), g.speak("Гоблин, привет"), g.turn(), g.said()
    g.turn(12000)
    assert talkers(g) == []
    g.lua.execute("Osi.IsSpeakerReserved = function(c) return c == '%s' and 1 or 0 end" % PAL)
    g.turn(120000)
    assert talkers(g) == []
    g.lua.execute("Osi.IsSpeakerReserved = function() return 0 end")
    g.turn(12000)
    assert talkers(g) == ["Олаф"]


def test_farewell_ends_dialogue():
    g = crowd()
    reply("Бывай"), g.speak("Ну всё, хозяин, до свидания"), g.turn()
    g.speak("Пойдём налево?")
    assert g.turn() == []


def test_world_speaks_rarely_but_players_any_time():
    g = Game().server(economy=True, rare=None)
    L = g.lua.globals()
    for i in range(12):
        L.person(f"3000000{i:x}-0000-0000-0000-000000000001", f"Житель{i}", 3, None, "X")
    heard = 0
    for i in range(60):  # час прогулки по людной улице, с убийствами
        if i % 5 == 0:
            g.fire("KilledBy", GOB2 if GOB2 in L.people else GOB, None, HERO, 0)
        assert g.turn(60000) == []
        heard += len(talkers(g))
    assert 5 <= heard <= 8
    for _ in range(3):
        reply("Ну?"), g.speak("Привет, гоблин")
        assert len(g.turn()) == 1


def test_naked_arrest_ignores_the_timer():
    g = Game().server(economy=True, rare=None)
    g.add(GOB, "Стражник Олаф", 3, tpl="DEN_Guard")
    g.lua.globals().people[HERO].naked = True
    g.turn(7000)
    assert "арестован" in g.info()


class FakeTts(BaseHTTPRequestHandler):
    seen, plan = [], []

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        FakeTts.seen.append((self.path, self.headers["x-goog-api-key"], body))
        code, payload = FakeTts.plan.pop(0)
        self.send_response(code)
        self.end_headers()
        self.wfile.write(payload)

    def log_message(self, *a):
        pass


def sse(mime, *chunks):
    import base64
    return b"".join(b"data: " + json.dumps({"candidates": [{"content": {"parts": [
        {"inlineData": {"mimeType": mime, "data": base64.b64encode(c).decode()}}]}}]}).encode() + b"\r\n\r\n" for c in chunks)


def test_live_voice():
    import io
    import wave

    import live_voice
    import pytest
    s = HTTPServer(("127.0.0.1", 0), FakeTts)
    threading.Thread(target=s.serve_forever, daemon=True).start()
    v = live_voice.LiveVoice("K", ["one", "two"], f"http://127.0.0.1:{s.server_port}/{{}}")
    msg = {"npc": "n", "gender": "Female", "race": "goblin", "mood": "испуганно", "text": "Ай!"}
    f = io.BytesIO()
    with wave.open(f, "wb") as w:
        w.setnchannels(1), w.setsampwidth(2), w.setframerate(24000), w.writeframes(b"\1\0" * 10)
    FakeTts.plan[:] = [(429, b'{"quotaId": "RequestsPerDay"}'), (200, sse("audio/L16; rate=16000", b"\1\0", b"\2\0"))]
    assert list(v.stream(msg)) == [(16000, b"\1\0"), (16000, b"\2\0")]
    path, key, body = FakeTts.seen[-1]
    text = body["contents"][0]["parts"][0]["text"]
    assert path == "/two" and key == "K" and "испуганно" in text and "гоблин" in text and text.endswith("Ай!")
    assert body["generationConfig"]["speechConfig"]["voiceConfig"]["prebuiltVoiceConfig"]["voiceName"] in live_voice.FEMALE
    FakeTts.plan[:] = [(200, sse("audio/wav", f.getvalue()))]  # первая модель на паузе из-за дневного лимита
    assert list(v.stream(msg)) == [(24000, b"\1\0" * 10)]
    FakeTts.plan[:] = [(200, b"")]
    with pytest.raises(live_voice.NoVoice):
        list(v.stream(msg))


def test_mood_reaches_the_speaker():
    g = Game().server()
    reply("Не бей!", mood="испуганно"), g.speak("Привет"), g.turn()
    m = [m for m in g.said() if m["kind"] == "npc"][0]
    assert m["mood"] == "испуганно" and m["race"] == "human"
