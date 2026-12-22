RADIUS = { whisper = 4, normal = 10, shout = 22 }
WARN_AT, ATTACK_AT = 2, 4
MAX_NPCS, MAX_FACTS, MAX_TURNS = 150, 12, 12
SKILLS = {
    Persuasion = "Убеждение", Deception = "Обман", Intimidation = "Запугивание", Performance = "Выступление",
    Insight = "Проницательность", Athletics = "Атлетика", Acrobatics = "Акробатика", SleightOfHand = "Ловкость рук",
    Stealth = "Скрытность", Arcana = "Магия", History = "История", Investigation = "Анализ", Nature = "Природа",
    Religion = "Религия", AnimalHandling = "Уход за животными", Medicine = "Медицина", Perception = "Внимательность",
    Survival = "Выживание",
}
COMPANIONS = { -- никогда не нападают из-за слов
    ["c7c13742-bacd-460a-8f65-f864fe41f255"] = true, ["3ed74f06-3c60-42dc-83f6-f034cb47c679"] = true,
    ["ad9af97d-75da-406a-ae13-7071c563f604"] = true, ["58a69333-40bf-8358-1d17-fff240d7fb12"] = true,
    ["c774d764-4a17-48dc-b470-32ace9ce447d"] = true, ["2c76687d-93a2-477b-8b18-8a14b549304c"] = true,
}
Speaking, Partner, Pending, Waiting, Events = {}, {}, {}, {}, {}

function Now() return Ext.Timer.MonotonicTime() end
function Yes(v) return v == 1 or v == true end
function Bare(guid) return guid and string.sub(guid, -36) end
function Log(s) Ext.Utils.Print("[LivingDnD] " .. s) end
function Int(v, lo, hi, default) return math.max(lo, math.min(hi, math.floor(tonumber(v) or default))) end

function NameOf(guid)
    local ok, s = pcall(function() return Osi.ResolveTranslatedString(Osi.GetDisplayName(guid)) end)
    return ok and s and s ~= "" and s or "Незнакомец"
end

function TemplateName(guid)
    local ok, s = pcall(function() return Ext.Entity.Get(guid).ServerCharacter.Template.Name end)
    return ok and s or ""
end

-- Всё, что должно откатываться вместе с сохранением, лежит здесь.
function Vars()
    local p = PersistentVars
    for _, k in ipairs({ "npc", "protect", "rumors", "quests", "truce", "journal", "xpPaid", "boss", "looks", "jail", "wanted", "roused" }) do p[k] = p[k] or {} end
    return p
end

function StateOf(guid)
    local all = Vars().npc
    if not all[guid] then
        local count, oldest = 0, nil
        for g, s in pairs(all) do
            count = count + 1
            if not oldest or s.at < all[oldest].at then oldest = g end
        end
        if count >= MAX_NPCS then all[oldest] = nil end
        all[guid] = { tension = 0, warned = false, att = {}, facts = {}, seen = {}, turns = {} }
    end
    all[guid].at = Ext.Timer.ClockEpoch()
    return all[guid]
end

local function push(list, value, max)
    for _, v in ipairs(list) do if v == value then return end end
    table.insert(list, value)
    while #list > max do table.remove(list, 1) end
end
function AddFact(guid, text) if text ~= "" then push(StateOf(guid).facts, Cut(text, 400), MAX_FACTS) end end
function AddTurn(guid, text) push(StateOf(guid).turns, Cut(text, 500), MAX_TURNS) end

-- Отношение этого NPC к этому персонажу, -10..10. Вместе с ним меняется отношение
-- самой игры, а от него зависят цены в окне торговли.
function Attitude(guid, char) return StateOf(guid).att[char] or 0 end
function ChangeAttitude(guid, char, delta)
    local s = StateOf(guid)
    local old = s.att[char] or 0
    s.att[char] = Int(old + delta, -10, 10, 0)
    local change = s.att[char] - old
    if change ~= 0 and not COMPANIONS[guid] then pcall(Osi.AddAttitudeTowardsPlayer, guid, char, change * 8) end
end

function AddRumor(region, text)
    local r = Vars().rumors
    r[region] = r[region] or {}
    push(r[region], Cut(text, 300), 8)
end

-- Сюжетные персонажи обычно имеют шаблон с префиксом S_. Лучше защитить лишнего, чем сломать квест.
function IsProtected(guid)
    if COMPANIONS[guid] then return true end
    local manual = Vars().protect[guid]
    if manual ~= nil then return manual end
    return Yes(Osi.IsImmortal(guid)) or string.sub(TemplateName(guid), 1, 2) == "S_"
end

-- Главные злодеи: говорят, но от боя их не отговорить. Остальных врагов можно, даже сюжетных.
local BOSSES = { "Ragzlin", "Priestess", "Gut", "Minthara", "Ketheric", "Gortash", "Orin", "Raphael", "Cazador", "Hag", "Ethel",
    "Balthazar", "Myrkul", "Nere", "Grym", "Yurgir", "Kagha", "Ansur", "Viconia", "Sarevok", "Netherbrain", "Commander_Zhalk" }
function IsBoss(guid)
    local manual = Vars().boss[guid]
    if manual ~= nil then return manual end
    local name = "_" .. TemplateName(guid) .. "_"
    for _, b in ipairs(BOSSES) do if string.find(name, "_" .. b .. "_", 1, true) then return true end end
    return false
end

function IsControlled(guid) -- управляется живым игроком
    if not Yes(Osi.IsPlayer(guid)) then return false end
    if not COMPANIONS[guid] then return true end
    local uid = Osi.GetReservedUserID(guid)
    return uid ~= nil and Bare(Osi.GetCurrentCharacter(uid)) == guid
end

-- "out": без сознания, "asleep": спит. Такой NPC не слышит и молчит, пока его не растолкают через мастера.
function DownState(guid)
    local ok, state = pcall(function()
        if Yes(Osi.HasActiveStatus(guid, "KNOCKED_OUT")) or Yes(Osi.HasActiveStatusWithGroup(guid, "SG_Unconscious")) then return "out" end
        return Yes(Osi.HasActiveStatusWithGroup(guid, "SG_Sleeping")) and "asleep" or nil
    end)
    return ok and state or nil
end
function IsCaptive(guid) return DownState(guid) == "out" end

function CanTalk(guid, withDown)
    if not withDown and not Vars().roused[guid] and DownState(guid) then return false end
    return Yes(Osi.IsCharacter(guid)) and not Yes(Osi.IsDead(guid)) and Yes(Osi.IsOnStage(guid))
        and not IsControlled(guid) and not Yes(Osi.IsSummon(guid)) and not Yes(Osi.IsSpeakerReserved(guid))
end

local function positionOf(entity)
    local t = entity.Transform and entity.Transform.Transform
    return t and t.Translate
end

function Near(center, radius, withDown) -- NPC вокруг, от ближнего к дальнему
    local me = Ext.Entity.Get(center)
    local p, out = me and positionOf(me), {}
    if not p then return out end
    for _, e in ipairs(Ext.Entity.GetAllEntitiesWithComponent("ServerCharacter")) do
        local q = positionOf(e)
        if q and e.Uuid then
            local dx, dy, dz = p[1] - q[1], p[2] - q[2], p[3] - q[3]
            local d = math.sqrt(dx * dx + dy * dy + dz * dz)
            local guid = e.Uuid.EntityUuid
            if d <= radius and guid ~= center and CanTalk(guid, withDown) then table.insert(out, { guid = guid, dist = d }) end
        end
    end
    table.sort(out, function(a, b) return a.dist < b.dist end)
    return out
end

function Within(a, b, radius)
    local d = Osi.GetDistanceTo(a, b)
    return d ~= nil and d <= radius
end

function AddEvent(text, where)
    table.insert(Events, { at = Now(), text = text, where = Bare(where) })
    if #Events > 40 then table.remove(Events, 1) end
end

-- Как герой выглядит со стороны. Любой части может не быть, поэтому каждая читается отдельно.
function HeroLook(char)
    local look = { name = NameOf(char), about = Vars().looks[char] }
    local function read(key, fn)
        local ok, v = pcall(fn)
        if ok and v ~= nil and v ~= "" then look[key] = v end
    end
    local e = Ext.Entity.Get(char)
    read("race", function() return Osi.GetRace(char, 1) end)
    read("gender", function() return Osi.GetGender(char, 1) end)
    read("level", function() return Osi.GetLevel(char) end)
    read("hp", function() return math.floor(Osi.GetHitpointsPercentage(char)) end)
    read("class", function()
        return Ext.StaticData.Get(e.Classes.Classes[1].ClassUUID, "ClassDescription").DisplayName:Get()
    end)
    read("muscular", function() return e.CharacterCreationStats.BodyShape == 1 or nil end)
    read("beard", function()
        for _, id in ipairs(e.CharacterCreationAppearance.Visuals) do
            local v = Ext.StaticData.Get(id, "CharacterCreationAppearanceVisual")
            if v and string.find(tostring(v.SlotName), "Beard") then return true end
        end
    end)
    read("armor", function()
        local item = Osi.GetEquippedItem(char, "Breast")
        return item and NameOf(item)
    end)
    read("naked", function() return IsNaked(char) or nil end)
    read("hair", function() -- название цвета, например "Ярко-розовый"
        return Ext.StaticData.Get(e.CharacterCreationAppearance.HairColor, "CharacterCreationHairColor").DisplayName:Get()
    end)
    read("tattoo", function()
        for _, el in ipairs(e.CharacterCreationAppearance.Elements) do
            local m = Ext.StaticData.Get(el.Material, "CharacterCreationAppearanceMaterial")
            if m and string.find(tostring(m.MaterialTypeName) .. tostring(m.MaterialType), "Tattoo") then return true end
        end
    end)
    read("arrested", function() return FineFor(char) and true or nil end)
    read("wanted", function() return Vars().wanted[char] end)
    return look
end

-- Журнал действий игрока. Важное (major) очевидцы запоминают надолго и разносят слухами.
function Deed(char, kind, text, major)
    char = Bare(char)
    if not char or not Yes(Osi.IsPlayer(char)) then return end
    local all = Vars().journal
    all[char] = all[char] or { name = NameOf(char), counts = {}, log = {} }
    local j, t = all[char], Ext.Timer.ClockEpoch()
    j.counts[kind] = (j.counts[kind] or 0) + 1
    local last = j.log[#j.log]
    if last and last.text == text and t - last.at < 60 then
        last.times, last.at = (last.times or 1) + 1, t
        return
    end
    table.insert(j.log, { at = t, text = Cut(text, 300), region = Osi.GetRegion(char) })
    while #j.log > 100 do table.remove(j.log, 1) end
    local told, line = false, NameOf(char) .. " " .. text
    for _, n in ipairs(Near(char, 18)) do
        if Yes(Osi.HasLineOfSight(n.guid, char)) then
            if major then AddFact(n.guid, "Видел: " .. line) else push(StateOf(n.guid).seen, Cut(line, 200), 10) end
            told = told or not COMPANIONS[n.guid]
        end
    end
    if major and told then AddRumor(Osi.GetRegion(char), line) end
end

function JournalOf(char, count)
    local j, out = Vars().journal[char], {}
    if not j then return { counts = {}, recent = out } end
    for i = math.max(1, #j.log - count + 1), #j.log do
        local e = j.log[i]
        table.insert(out, e.text .. (e.times and (" x" .. e.times) or ""))
    end
    return { counts = j.counts, recent = out }
end

function EventsNear(guid)
    local out = {}
    for i = #Events, 1, -1 do
        local e = Events[i]
        if Now() - e.at > 180000 then
            table.remove(Events, i)
        elseif #out < 8 and Within(e.where, guid, 30) then
            table.insert(out, 1, string.format("%d сек. назад: %s", (Now() - e.at) // 1000, e.text))
        end
    end
    return out
end

Brain = NewOutbox("req.json")
Answers = NewInbox("res.json")
-- key: guid NPC или "master". На один ключ не больше одного запроса.
function Ask(key, req, context)
    req.key = key
    Brain.send(req)
    context.id, context.at, context.kind = req.id, Now(), req.kind
    Waiting[key] = context
end
function Tell(msg) Channels.Say:Broadcast(msg) end
