local COMMENT_EVERY_MS, ECO_COMMENT_MS = 25000, 120000
local lastComment = -ECO_COMMENT_MS
local corpses = {}

function Comment(guid, char, actor, extra)
    if Now() - lastComment < (Economy() and ECO_COMMENT_MS or COMMENT_EVERY_MS)
        or ((Focus.npc ~= guid or RareMs() > 0) and not MayInitiate()) or Waiting[guid] or Pending[guid] then return false end
    lastComment = Now()
    Initiated()
    AskNpc(guid, { lines = {}, chars = { char } }, extra)
    Waiting[guid].actor = actor
    return true
end

-- Высказывается недавний собеседник, а если его нет, ближайший очевидец.
local function react(text, where, actor, risen)
    if Economy() then
        for _, n in ipairs(Near(where, 15)) do
            if not COMPANIONS[n.guid] and not Yes(Osi.IsInCombat(n.guid)) and Yes(Osi.HasLineOfSight(n.guid, where)) then
                return BarkEvent(n.guid, risen)
            end
        end
        return
    end
    for char, p in pairs(Partner) do
        if p.npc ~= where and Now() - p.at < 180000 and Within(where, p.npc, 30) and CanTalk(p.npc)
            and Comment(p.npc, char, actor, { kind = "event", what = text }) then
            return
        end
    end
    for _, n in ipairs(Near(where, 15)) do
        if not COMPANIONS[n.guid] and not Yes(Osi.IsInCombat(n.guid)) and Yes(Osi.HasLineOfSight(n.guid, where)) then
            local char = Yes(Osi.IsPlayer(actor or where)) and (actor or where) or Bare(Osi.GetHostCharacter())
            Comment(n.guid, char, actor, { kind = "event", what = text })
            return
        end
    end
end

Ext.Osiris.RegisterListener("KilledBy", 4, "after", function(victim, _, attacker)
    victim, attacker = Bare(victim), Bare(attacker)
    local text = NameOf(attacker) .. " убивает: " .. NameOf(victim)
    AddEvent(text, victim)
    if Yes(Osi.IsPlayer(attacker)) and not Yes(Osi.IsPlayer(victim)) then
        QuestProgress("kill")
        CalibrateXp(victim)
        local corpse = { guid = victim, name = NameOf(victim), at = Now(), seen = {} }
        for _, n in ipairs(Near(victim, 18)) do
            if Yes(Osi.HasLineOfSight(n.guid, victim)) then
                corpse.seen[n.guid] = true
                AddFact(n.guid, "Своими глазами видел: " .. text)
            end
        end
        Deed(attacker, "Убийства", "убивает: " .. NameOf(victim))
        table.insert(corpses, corpse)
        if #corpses > 12 then table.remove(corpses, 1) end
    end
    react(text, victim, attacker)
end)
Ext.Osiris.RegisterListener("Resurrected", 1, "after", function(char)
    char = Bare(char)
    for i = #corpses, 1, -1 do if corpses[i].guid == char then table.remove(corpses, i) end end
    AddEvent(NameOf(char) .. " воскресает из мёртвых", char)
    react(NameOf(char) .. " воскресает из мёртвых", char, nil, true)
end)
Ext.Osiris.RegisterListener("CastedSpell", 5, "after", function(caster, spell)
    if Yes(Osi.IsPlayer(caster)) then AddEvent(NameOf(caster) .. " применяет " .. tostring(spell), caster) end
    Deed(caster, "Заклинания и приёмы", "применяет " .. tostring(spell))
end)

local function deedOn(event, arity, handler)
    Ext.Osiris.RegisterListener(event, arity, "after", function(...)
        local ok, err = pcall(handler, ...) -- незнакомый предмет не должен ломать журнал
        if not ok then Log(event .. ": " .. tostring(err)) end
    end)
end
deedOn("UseFinished", 3, function(c, item) Deed(c, "Использованные вещи", "использует: " .. NameOf(item)) end)
deedOn("Equipped", 2, function(item, c) Deed(c, "Смена снаряжения", "надевает: " .. NameOf(item)) end)
deedOn("DroppedBy", 2, function(item, c) Deed(c, "Брошенные вещи", "бросает на землю: " .. NameOf(item)) end)
deedOn("OnThrown", 7, function(item, _, c) Deed(c, "Броски", "швыряет: " .. NameOf(item)) end)
deedOn("DestroyedBy", 4, function(item, _, c) Deed(c, "Разрушения", "ломает: " .. NameOf(item)) end)
deedOn("Unlocked", 3, function(item, c) Deed(c, "Взломы и замки", "открывает замок: " .. NameOf(item)) end)
deedOn("CharacterStoleItem", 10, function(c, item) Deed(c, "Кражи", "крадёт: " .. NameOf(item), true) end)
deedOn("LeveledUp", 1, function(c) Deed(c, "Новые уровни", "становится опытнее") end)
deedOn("ShortRested", 1, function(c) Deed(c, "Короткие отдыхи", "отдыхает") end)
deedOn("DownedChanged", 2, function(c, down) if Yes(down) then Deed(c, "Падения в бою", "падает без сил", true) end end)
deedOn("Resurrected", 1, function(c) Deed(c, "Воскрешения", "возвращается из мёртвых", true) end)
deedOn("QuestUpdateUnlocked", 3, function(c, quest) Deed(c, "Продвижение заданий", "продвигает задание " .. tostring(quest)) end)
deedOn("AttackedBy", 7, function(target, c)
    target = Bare(target)
    if Yes(Osi.IsCharacter(target)) and not Yes(Osi.IsPlayer(target)) then Deed(c, "Атаки", "атакует: " .. NameOf(target)) end
end)
-- Преступление замечено: жертва знает виновника, и цены у неё вырастут.
deedOn("CrimeIsRegistered", 8, function(victim, crime, _, _, ...)
    victim = Bare(victim)
    if not victim or not Yes(Osi.IsCharacter(victim)) or Yes(Osi.IsDead(victim)) then return end
    for _, c in ipairs({ ... }) do
        c = Bare(c)
        if c and Ext.Entity.Get(c) and Yes(Osi.IsPlayer(c)) then
            AddFact(victim, NameOf(c) .. " совершил против меня преступление: " .. tostring(crime))
            Deed(c, "Замеченные преступления", "пойман на преступлении (" .. tostring(crime) .. "), жертва: " .. NameOf(victim), true)
            ChangeAttitude(victim, c, -3)
            Vars().wanted[c] = "преступление"
        end
    end
end)

-- Труп находят те, кто не видел убийства. Нашедший начинает расследование.
function SearchCorpses()
    for i = #corpses, 1, -1 do
        local c = corpses[i]
        local age = Now() - c.at
        if age > 1800000 then
            table.remove(corpses, i)
        elseif age > 15000 then
            for _, n in ipairs(Near(c.guid, 9)) do
                local g = n.guid
                if not COMPANIONS[g] and not c.seen[g] and not Yes(Osi.IsInCombat(g)) and Yes(Osi.HasLineOfSight(g, c.guid)) then
                    local suspect
                    for char in pairs(Partner) do if Within(char, g, 25) then suspect = char end end
                    local host = Bare(Osi.GetHostCharacter())
                    if not suspect and Within(host, g, 25) then suspect = host end
                    local what = NameOf(g) .. " находит тело: " .. c.name
                    if not Comment(g, suspect or host, nil, { kind = "event", what = what,
                        case = { victim = c.name, playersNear = suspect ~= nil } }) then return end
                    table.remove(corpses, i)
                    StateOf(g).case = { victim = c.name }
                    AddEvent(what, c.guid)
                    AddRumor(Osi.GetRegion(g), "Найдено тело: " .. c.name .. ". Убийца неизвестен.")
                    if suspect then SetFocus(g) end
                    if IsProtected(g) then Osi.LookAtEntity(g, c.guid, 5.0) else Osi.CharacterMoveTo(g, c.guid, "Run", "") end
                    return
                end
            end
        end
    end
end

function RaiseAlarm(guid, char, accused)
    local victim = StateOf(guid).case and StateOf(guid).case.victim
    local text = accused and (NameOf(guid) .. " обвиняет " .. NameOf(char) .. " в убийстве: " .. tostring(victim))
        or (NameOf(guid) .. " поднимает тревогу из-за " .. NameOf(char))
    AddEvent(text, guid)
    AddRumor(Osi.GetRegion(guid), text)
    for _, n in ipairs(Near(guid, 20)) do
        if not COMPANIONS[n.guid] and not Vars().truce[n.guid] then
            local s = StateOf(n.guid)
            s.tension = math.min(ATTACK_AT - 1, s.tension + (accused and 2 or 1))
            s.warned = s.tension >= WARN_AT
            AddFact(n.guid, text)
            Osi.LookAtEntity(n.guid, char, 4.0)
        end
    end
    local s = StateOf(guid)
    if accused then
        Vars().wanted[char] = "обвинение в убийстве"
        s.case, s.tension, s.warned = nil, ATTACK_AT - 1, true -- последний шанс объясниться
    end
    Tell({ kind = "info", text = text .. "!" })
end
