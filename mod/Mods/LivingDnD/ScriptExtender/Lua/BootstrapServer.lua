Ext.Require("Shared.lua")

PersistentVars = {}

local RADIUS = { whisper = 4, normal = 10, shout = 22 }
local STICKY_MS = 60000      -- сколько NPC остаётся собеседником
local GATHER_MS = 1200       -- ждём, не добавит ли кто-то ещё
local SPEAKING_MAX_MS = 25000
local REPLY_MAX_MS = 60000
local EVENT_KEEP_MS, EVENT_RADIUS = 180000, 30
local COMMENT_EVERY_MS = 25000
local WARN_AT, ATTACK_AT = 2, 4
local SKILLS = { Persuasion = "Убеждение", Deception = "Обман", Intimidation = "Запугивание",
    Performance = "Выступление", Insight = "Проницательность" }

-- Спутники: никогда не нападают из-за слов.
local COMPANIONS = {
    ["c7c13742-bacd-460a-8f65-f864fe41f255"] = true, ["3ed74f06-3c60-42dc-83f6-f034cb47c679"] = true,
    ["ad9af97d-75da-406a-ae13-7071c563f604"] = true, ["58a69333-40bf-8358-1d17-fff240d7fb12"] = true,
    ["c774d764-4a17-48dc-b470-32ace9ce447d"] = true, ["2c76687d-93a2-477b-8b18-8a14b549304c"] = true,
}

local brain = NewOutbox("req.json")
local answers = NewInbox("res.json")
local speaking, partner, pending, waiting = {}, {}, {}, {}
local events, commented = {}, {}

local function now() return Ext.Timer.MonotonicTime() end
local function yes(v) return v == 1 or v == true end
local function bare(guid) return guid and string.sub(guid, -36) end
local function log(s) Ext.Utils.Print("[LivingDnD] " .. s) end

local function nameOf(guid)
    local ok, s = pcall(function() return Osi.ResolveTranslatedString(Osi.GetDisplayName(guid)) end)
    return ok and s and s ~= "" and s or "Незнакомец"
end

local function templateName(guid)
    local ok, s = pcall(function() return Ext.Entity.Get(guid).ServerCharacter.Template.Name end)
    return ok and s or ""
end

local function vars()
    local p = PersistentVars
    p.npc = p.npc or {}
    p.protect = p.protect or {}
    p.campaign = p.campaign or (tostring(Ext.Timer.ClockEpoch()) .. "-" .. tostring(math.random(100000, 999999)))
    return p
end

local function stateOf(guid)
    local all = vars().npc
    all[guid] = all[guid] or { tension = 0, warned = false, attitude = 0 }
    return all[guid]
end

-- Сюжетные персонажи в игре обычно имеют шаблон с префиксом S_.
-- Лучше защитить лишнего, чем сломать квест; переключается командами в консоли.
local function isProtected(guid)
    if COMPANIONS[guid] then return true end
    local manual = vars().protect[guid]
    if manual ~= nil then return manual end
    return yes(Osi.IsImmortal(guid)) or string.sub(templateName(guid), 1, 2) == "S_"
end

local function positionOf(entity)
    local t = entity.Transform and entity.Transform.Transform
    return t and t.Translate
end

-- Персонаж, которым сейчас управляет живой игрок. Спутники под управлением ИИ разговаривают.
local function isControlled(guid)
    if not yes(Osi.IsPlayer(guid)) then return false end
    if not COMPANIONS[guid] then return true end
    local uid = Osi.GetReservedUserID(guid)
    return uid ~= nil and bare(Osi.GetCurrentCharacter(uid)) == guid
end

local function canTalk(guid)
    return yes(Osi.IsCharacter(guid)) and not yes(Osi.IsDead(guid)) and yes(Osi.IsOnStage(guid))
        and not isControlled(guid) and not yes(Osi.IsSummon(guid)) and not yes(Osi.IsSpeakerReserved(guid))
end

local function listeners(char, radius)
    local me = Ext.Entity.Get(char)
    local p = me and positionOf(me)
    local out = {}
    if not p then return out end
    for _, e in ipairs(Ext.Entity.GetAllEntitiesWithComponent("ServerCharacter")) do
        local q = positionOf(e)
        if q and e.Uuid then
            local dx, dy, dz = p[1] - q[1], p[2] - q[2], p[3] - q[3]
            local d = math.sqrt(dx * dx + dy * dy + dz * dz)
            local guid = e.Uuid.EntityUuid
            if d <= radius and canTalk(guid) then table.insert(out, { guid = guid, dist = d }) end
        end
    end
    table.sort(out, function(a, b) return a.dist < b.dist end)
    return out
end

-- Обращение по имени: "Астариона", "Астарион, ..." Последняя буква отброшена из-за падежей.
local function isNamed(text, guid)
    local first = string.match(Lower(nameOf(guid)), "^[^%s]+")
    local len = first and utf8.len(first) or 0
    if len < 3 then return false end
    if len >= 5 then first = string.sub(first, 1, utf8.offset(first, -1) - 1) end
    return string.find(" " .. text, "[%s%p]" .. first:gsub("%p", "%%%0")) ~= nil
end

local function choosePartner(char, heard, text)
    text = Lower(text)
    for _, n in ipairs(heard) do if isNamed(text, n.guid) then return n end end
    local old = partner[char]
    if old and now() - old.at < STICKY_MS then
        for _, n in ipairs(heard) do if n.guid == old.npc then return n end end
    end
    for _, n in ipairs(heard) do
        -- спутники всегда рядом, поэтому без имени уступают слово остальным
        if not COMPANIONS[n.guid] and yes(Osi.HasLineOfSight(n.guid, char)) then return n end
    end
    return heard[1]
end

Channels.Speech:SetHandler(function(d, user)
    local uid = (user & 0xffff0000) | 1
    local char = bare(Osi.GetCurrentCharacter(uid))
    if not char then return end
    if d.speaking ~= nil then speaking[uid] = d.speaking and { at = now(), char = char } or nil end
    if type(d.text) ~= "string" or d.text == "" then return end
    if yes(Osi.IsSpeakerReserved(char)) then return end -- идёт обычный диалог игры

    local heard = listeners(char, RADIUS[d.loud] or RADIUS.normal)
    local npc = choosePartner(char, heard, d.text)
    if not npc then return end
    partner[char] = { npc = npc.guid, at = now() }
    local talk = pending[npc.guid] or { lines = {}, chars = {} }
    pending[npc.guid] = talk
    talk.at, talk.dist = now(), npc.dist
    if #talk.lines < 12 then
        table.insert(talk.lines, { name = nameOf(char), text = Cut(d.text, 1200), loud = d.loud })
        table.insert(talk.chars, char)
    end
end)

local function describe(guid, dist, char)
    local s = stateOf(guid)
    return {
        id = guid, name = nameOf(guid), template = templateName(guid),
        race = Osi.GetRace(guid, 1), gender = Osi.GetGender(guid, 1), level = Osi.GetLevel(guid),
        distance = dist and math.floor(dist), hp = Osi.GetHitpointsPercentage(guid),
        enemy = yes(Osi.IsEnemy(guid, char)), inCombat = yes(Osi.IsInCombat(guid)),
        protected = isProtected(guid), tension = s.tension, warned = s.warned, attitude = s.attitude,
    }
end

local function eventsFor(guid)
    local out = {}
    for i = #events, 1, -1 do
        local e = events[i]
        if now() - e.at > EVENT_KEEP_MS then
            table.remove(events, i)
        elseif #out < 8 then
            local d = Osi.GetDistanceTo(e.where, guid)
            if d and d <= EVENT_RADIUS then
                table.insert(out, 1, string.format("%d сек. назад: %s", (now() - e.at) // 1000, e.text))
            end
        end
    end
    return out
end

local function ask(guid, talk, extra)
    local char = talk.chars[1]
    local req = {
        kind = "speech", campaign = vars().campaign, region = Osi.GetRegion(char),
        npc = describe(guid, talk.dist, char), lines = talk.lines, events = eventsFor(guid),
    }
    for k, v in pairs(extra or {}) do req[k] = v end
    brain.send(req)
    waiting[guid] = { id = req.id, at = now(), talk = talk, outcome = extra ~= nil }
end

local function someoneSpeakingNear(guid)
    for uid, s in pairs(speaking) do
        if now() - s.at > SPEAKING_MAX_MS then
            speaking[uid] = nil
        else
            local d = Osi.GetDistanceTo(s.char, guid)
            if d and d <= RADIUS.shout then return true end
        end
    end
    return false
end

local function startFight(guid, char)
    log("бой: " .. nameOf(guid) .. " против " .. nameOf(char))
    Osi.SetRelationTemporaryHostile(guid, char)
    Osi.EnterCombat(guid, char)
end

-- ИИ только предлагает, решение о последствиях принимает этот код.
local function applyMood(guid, char, a)
    local s = stateOf(guid)
    local sev = math.max(-2, math.min(3, math.floor(tonumber(a.severity) or 0)))
    s.attitude = math.max(-10, math.min(10, s.attitude - sev))
    s.tension = math.max(0, math.min(6, s.tension + sev))
    if s.tension < WARN_AT then s.warned = false end
    if sev <= 0 or yes(Osi.IsInCombat(guid)) then return end
    if isProtected(guid) then
        s.tension = math.min(s.tension, ATTACK_AT - 1)
        s.warned = s.tension >= WARN_AT
        return
    end
    -- второй шанс: сначала предупреждение, сразу в бой только при крайней угрозе
    if (s.tension >= ATTACK_AT and s.warned) or (sev == 3 and a.immediate == true) then
        s.tension, s.warned = 0, false
        startFight(guid, char)
    elseif s.tension >= WARN_AT then
        s.warned = true
    end
end

-- Событие видят все; вслух комментирует тот, с кем недавно говорили.
local function happened(text, where, actor, comment)
    where, actor = bare(where), bare(actor)
    table.insert(events, { at = now(), text = text, where = where })
    if #events > 40 then table.remove(events, 1) end
    if not comment then return end
    for char, p in pairs(partner) do
        local guid = p.npc
        local d = Osi.GetDistanceTo(where, guid)
        if guid ~= where and now() - p.at < EVENT_KEEP_MS and d and d <= EVENT_RADIUS and canTalk(guid)
            and not waiting[guid] and not pending[guid]
            and now() - (commented[guid] or -COMMENT_EVERY_MS) >= COMMENT_EVERY_MS then
            commented[guid] = now()
            ask(guid, { lines = {}, chars = { char } }, { kind = "event", what = text })
            waiting[guid].actor = actor
            return
        end
    end
end

Ext.Osiris.RegisterListener("KilledBy", 4, "after", function(victim, _, attacker)
    happened(nameOf(attacker) .. " убивает: " .. nameOf(victim), victim, attacker, true)
end)
Ext.Osiris.RegisterListener("Resurrected", 1, "after", function(char)
    happened(nameOf(char) .. " воскресает из мёртвых", char, nil, true)
end)
Ext.Osiris.RegisterListener("CastedSpell", 5, "after", function(caster, spell)
    if yes(Osi.IsPlayer(caster)) then
        happened(nameOf(caster) .. " применяет " .. tostring(spell), caster, caster, false)
    end
end)

local function rollCheck(char, c)
    local dc = math.max(5, math.min(30, math.floor(tonumber(c.dc) or 15)))
    local die = Osi.Random(20) + 1
    local bonus = (tonumber(Osi.CalculatePassiveSkill(char, c.skill)) or 10) - 10
    local success = die == 20 or (die ~= 1 and die + bonus >= dc)
    local text = string.format("%s, %s: %d %s %d = %d против СЛ %d. %s", nameOf(char), SKILLS[c.skill],
        die, bonus < 0 and "-" or "+", math.abs(bonus), die + bonus, dc, success and "Успех!" or "Провал.")
    return success, text
end

local function handle(a)
    local guid = a.npc
    local w = guid and waiting[guid]
    if not w or w.id ~= a.req then return end
    waiting[guid] = nil
    if a.error then log("ИИ: " .. tostring(a.error)) return end
    if yes(Osi.IsDead(guid)) then return end
    local chars = w.talk.chars
    local char = chars[math.floor(tonumber(a.line) or #chars)] or chars[#chars]
    if w.actor then -- за увиденное отвечает тот, кто это сделал, и только если это игрок
        if yes(Osi.IsPlayer(w.actor)) then char = w.actor else a.severity = 0 end
    end
    for _, p in pairs(partner) do if p.npc == guid and #w.talk.lines > 0 then p.at = now() end end

    if type(a.check) == "table" and SKILLS[a.check.skill] and not w.outcome then
        local success, text = rollCheck(char, a.check)
        Channels.Say:Broadcast({ kind = "roll", roll = text })
        ask(guid, w.talk, { kind = "outcome", success = success, goal = a.check.goal, skill = a.check.skill })
        return
    end
    Channels.Say:Broadcast({ kind = "npc", npc = guid, name = nameOf(guid), gender = Osi.GetGender(guid, 1),
        text = Cut(tostring(a.say or ""), 1500) })
    applyMood(guid, char, a)
end

Ext.Events.SessionLoaded:Subscribe(function()
    vars()
    Every(250, function()
        for _, a in ipairs(answers.poll()) do handle(a) end
        for guid, w in pairs(waiting) do
            if now() - w.at > REPLY_MAX_MS then
                waiting[guid] = nil
                log("нет ответа от программы-спутника. Она запущена у хоста?")
            end
        end
        for guid, talk in pairs(pending) do
            if not waiting[guid] and now() - talk.at > GATHER_MS and not someoneSpeakingNear(guid) then
                pending[guid] = nil
                if not yes(Osi.IsDead(guid)) then ask(guid, talk) end
            end
        end
    end)
    Every(120000, function() -- со временем NPC остывают
        for _, s in pairs(vars().npc) do
            s.tension = math.max(0, s.tension - 1)
            if s.tension < WARN_AT then s.warned = false end
        end
    end)
    log("мод запущен")
end)

local function nearest()
    local n = listeners(bare(Osi.GetHostCharacter()), RADIUS.shout)[1]
    return n and n.guid
end

Ext.RegisterConsoleCommand("dnd_info", function()
    local g = nearest()
    if not g then return log("рядом никого") end
    local s = stateOf(g)
    log(string.format("%s | %s | %s | защищён: %s | напряжение %d | отношение %d", nameOf(g), g, templateName(g),
        tostring(isProtected(g)), s.tension, s.attitude))
end)
Ext.RegisterConsoleCommand("dnd_protect", function(_, value)
    local g = nearest()
    if not g then return log("рядом никого") end
    vars().protect[g] = value ~= "off"
    log(nameOf(g) .. " защищён: " .. tostring(isProtected(g)))
end)
