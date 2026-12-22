-- ИИ только предлагает. Что действительно произойдёт, решает этот файл.
local MASTER_STATUS = { BLESS = true, BANE = true, PRONE = true, POISONED = true, BURNING = true }
local deals, tradeStart, discounts = {}, {}, {}
CombatTries = {}

local NATIVE = { Athletics = "Strength", Acrobatics = "Dexterity", SleightOfHand = "Dexterity", Stealth = "Dexterity",
    Arcana = "Intelligence", History = "Intelligence", Investigation = "Intelligence", Nature = "Intelligence", Religion = "Intelligence",
    AnimalHandling = "Wisdom", Insight = "Wisdom", Medicine = "Wisdom", Perception = "Wisdom", Survival = "Wisdom",
    Deception = "Charisma", Intimidation = "Charisma", Performance = "Charisma", Persuasion = "Charisma" }
local ABILITIES = { Strength = "Сила", Dexterity = "Ловкость", Constitution = "Телосложение", Intelligence = "Интеллект",
    Wisdom = "Мудрость", Charisma = "Харизма" }
local function modifier(char, ability) return ((tonumber(Osi.GetAbility(char, ability)) or 10) - 10) // 2 end

function RollCheck(char, c, extraDc)
    local dc = Int(c.dc, 5, 30, 15) + (extraDc or 0)
    local die = Osi.Random(20) + 1
    local bonus = (tonumber(Osi.CalculatePassiveSkill(char, c.skill)) or 10) - 10
    local title, native = SKILLS[c.skill], NATIVE[c.skill]
    -- навык через другую характеристику: мастерство остаётся, меняется модификатор
    if native and ABILITIES[c.ability] and c.ability ~= native then
        bonus = math.floor(bonus - modifier(char, native) + modifier(char, c.ability))
        title = title .. " (" .. ABILITIES[c.ability] .. ")"
    end
    local success = die == 20 or (die ~= 1 and die + bonus >= dc)
    Tell({ kind = "roll", roll = string.format("%s, %s: %d %s %d = %d против СЛ %d. %s", NameOf(char), title,
        die, bonus < 0 and "-" or "+", math.abs(bonus), die + bonus, dc, success and "Успех!" or "Провал.") })
    Deed(char, success and "Удачные проверки" or "Проваленные проверки",
        (success and "успешно применяет навык: " or "неудачно применяет навык: ") .. SKILLS[c.skill])
    return success
end

function StartFight(guid, char)
    Log("бой: " .. NameOf(guid) .. " против " .. NameOf(char))
    if Vars().truce[guid] then
        Vars().truce[guid] = nil
        Osi.SetCanJoinCombat(guid, 1)
    end
    Osi.SetRelationTemporaryHostile(guid, char)
    Osi.EnterCombat(guid, char)
end

function ApplyMood(guid, char, severity, immediate)
    local s, sev = StateOf(guid), Int(severity, -2, 3, 0)
    if sev ~= 0 then ChangeAttitude(guid, char, -sev) end
    s.tension = Int(s.tension + sev, 0, 6, 0)
    if s.tension < WARN_AT then s.warned = false end
    if sev <= 0 or Yes(Osi.IsInCombat(guid)) or IsCaptive(guid) then return end
    if IsProtected(guid) then
        s.tension = math.min(s.tension, ATTACK_AT - 1)
        s.warned = s.tension >= WARN_AT
    elseif (s.tension >= ATTACK_AT and s.warned) or (sev == 3 and immediate) then
        -- второй шанс: сначала предупреждение, сразу в бой только при крайней угрозе
        s.tension, s.warned = 0, false
        StartFight(guid, char)
    elseif s.tension >= WARN_AT then
        s.warned = true
    end
end

-- Опыт за мирный исход такой же, как за победу над этим врагом, и только один раз.
local function rewardFor(guid)
    local e = Ext.Entity.Get(guid)
    local reward = Ext.StaticData.Get(Ext.Stats.Get(e.Data.StatsId).XPReward, "ExperienceReward")
    local levels = reward.PerLevelRewards
    local i = math.max(1, Osi.GetLevel(guid) + (Vars().xpShift or 0))
    return levels[math.min(i, #levels)] or 0
end
local function gaveOut(guid)
    local e = Ext.Entity.Get(guid)
    return e and e.ServerExperienceGaveOut and e.ServerExperienceGaveOut.Experience
end
function PeaceXp(guids, how)
    local total = 0
    for _, g in ipairs(guids) do
        if not Vars().xpPaid[g] and not gaveOut(g) then
            local ok, xp = pcall(rewardFor, g)
            if ok and xp > 0 then
                Vars().xpPaid[g] = xp
                total = total + xp
                -- отметка самой игры "опыт выдан", чтобы не получить его ещё раз за убийство
                pcall(function()
                    local e = Ext.Entity.Get(g)
                    e:CreateComponent("ServerExperienceGaveOut")
                    e.ServerExperienceGaveOut.Experience = xp
                end)
            elseif not ok then
                Log("не удалось узнать опыт за " .. NameOf(g) .. ": " .. tostring(xp))
            end
        end
    end
    if total == 0 then return end
    for _, row in ipairs(Osi.DB_Players:Get(nil)) do Osi.AddExplorationExperience(Bare(row[1]), total) end
    Tell({ kind = "info", text = string.format("%s: +%d опыта каждому.", how, total) })
end
-- Сверка с игрой: после обычного убийства смотрим, сколько она дала на самом деле.
function CalibrateXp(guid)
    if Vars().xpChecked then return end
    Ext.Timer.WaitForRealtime(2000, function()
        pcall(function()
            local real = gaveOut(guid)
            if not real or real <= 0 then return end
            for _, shift in ipairs({ 0, 1, -1 }) do
                Vars().xpShift = shift
                if rewardFor(guid) == real then
                    Vars().xpChecked = true
                    Log("формула опыта сверена, сдвиг " .. shift)
                    return
                end
            end
            Vars().xpShift = 0
            Log("опыт за врага " .. real .. " не совпал с таблицей")
        end)
    end)
end

-- Перемирие: весь отряд этого боя (или та же фракция рядом, если бой ещё не начался), кроме боссов.
function Truce(guid, char)
    local combat, count, enemies = Osi.CombatGetGuidFor(guid), 0, {}
    local inCombat, faction = Yes(Osi.IsInCombat(guid)), Osi.GetFaction(guid)
    char = char or Bare(Osi.GetHostCharacter())
    local group = { { guid = guid } }
    for _, n in ipairs(Near(guid, 30)) do table.insert(group, n) end
    for _, n in ipairs(group) do
        local g = n.guid
        local same
        if inCombat then same = combat and Osi.CombatGetGuidFor(g) == combat else same = Osi.GetFaction(g) == faction end
        if not IsBoss(g) and not COMPANIONS[g] and not Yes(Osi.IsPlayer(g)) and not Yes(Osi.IsPartyMember(g, 1))
            and (g == guid or same) and Yes(Osi.IsEnemy(g, char)) then
            table.insert(enemies, g)
            Vars().truce[g] = true
            if inCombat then Osi.LeaveCombat(g) end
            Osi.SetCanJoinCombat(g, 0)
            local s = StateOf(g)
            s.tension, s.warned, s.alert = 0, false, nil
            CancelReport(g)
            count = count + 1
        end
    end
    CombatTries[guid] = nil
    if count == 0 then return end
    Tell({ kind = "info", text = "Мирный исход. Больше не нападут: " .. count })
    Deed(char, "Мирные исходы", "договаривается без боя: " .. NameOf(guid), true)
    PeaceXp(enemies, "Конфликт решён миром")
end

Ext.Osiris.RegisterListener("AttackedBy", 7, "after", function(defender, owner, attacker)
    local g, a = Bare(defender), Bare(owner)
    if not Vars().truce[g] or Yes(Osi.IsDead(g)) then return end
    if not Yes(Osi.IsPlayer(a)) then a = Bare(attacker) end
    if not Yes(Osi.IsPlayer(a)) then return end
    AddFact(g, NameOf(a) .. " вероломно нарушил перемирие")
    ChangeAttitude(g, a, -6)
    Deed(a, "Нарушенные перемирия", "нарушает перемирие с " .. NameOf(g), true)
    StartFight(g, a)
end)

-- Сделки: золото списывается только после подтверждения игроком (F7).
function OfferDeal(guid, char, amount, purpose)
    amount = Int(amount, 1, 5000, 1)
    deals[char] = { npc = guid, amount = amount, purpose = purpose, at = Now() }
    Tell({ kind = "info", text = string.format("%s, отдать %d зм (%s)? F7 подтвердить, минута на раздумья.", NameOf(char),
        amount, NameOf(guid)) })
end

function ConfirmDeal(char)
    local d = deals[char]
    local fine, guard = FineFor(char)
    if fine then d = { npc = guard, amount = fine, purpose = "fine", at = Now() } end
    deals[char] = nil
    if not d or Now() - d.at > 60000 then return end
    if not fine and (Yes(Osi.IsDead(d.npc)) or not Within(char, d.npc, RADIUS.shout)) then return end
    local before = Osi.UserGetGold(char) or 0
    if before < d.amount then return Tell({ kind = "info", text = "Не хватает золота." }) end
    Osi.UserAddGold(char, -d.amount)
    Ext.Timer.WaitForRealtime(400, function()
        if (Osi.UserGetGold(char) or 0) > before - d.amount then
            return Log("золото не списалось, сделка отменена")
        end
        if d.purpose == "fine" then return Release(char, "штраф уплачен") end
        AddFact(d.npc, NameOf(char) .. " заплатил " .. d.amount .. " зм")
        Deed(char, "Взятки и откупы", "платит " .. d.amount .. " зм: " .. NameOf(d.npc))
        if d.purpose == "truce" then Truce(d.npc, char) else ApplyMood(d.npc, char, -2) end
        CancelReport(d.npc)
    end)
end

-- Торговец помнит покупателя, его траты и последние вещи.
local function ledger(trader, char)
    local s = StateOf(trader)
    s.trade = s.trade or {}
    s.trade[char] = s.trade[char] or { visits = 0, spent = 0, earned = 0, items = {} }
    return s.trade[char]
end
function RememberTrade(trader, char, paid)
    local t = ledger(trader, char)
    if paid == 0 and #t.items == 0 then return end
    t.visits = t.visits + 1
    if paid >= 0 then t.spent = t.spent + paid else t.earned = t.earned - paid end
    if paid ~= 0 then Deed(char, "Сделки", "торгует: " .. NameOf(trader)) end
    if paid >= 100 then ChangeAttitude(trader, char, paid >= 1000 and 2 or 1) end
end

Ext.Osiris.RegisterListener("MovedFromTo", 4, "after", function(item, from, to, isTrade)
    local f, t = Bare(from), Bare(to)
    if not f or not t or f == t or not Yes(Osi.IsCharacter(f)) or not Yes(Osi.IsCharacter(t)) then return end
    local fp, tp = Yes(Osi.IsPlayer(f)), Yes(Osi.IsPlayer(t))
    if fp == tp then return end
    local player, npc = fp and f or t, fp and t or f
    if Yes(Osi.IsDead(npc)) then return end
    if Yes(isTrade) then
        local items = ledger(npc, player).items
        table.insert(items, (fp and "купил у героя: " or "продал герою: ") .. NameOf(item))
        while #items > 8 do table.remove(items, 1) end
    elseif fp then
        AddFact(npc, NameOf(player) .. " отдал: " .. NameOf(item))
        Deed(player, "Подарки", "отдаёт " .. NameOf(item) .. ": " .. NameOf(npc))
        ChangeAttitude(npc, player, Int((Osi.ItemGetGoldValue(item) or 0) // 50, 0, 3, 0))
    end
end)

-- Скидка возвращает часть потраченного после ближайшей торговли.
function GiveDiscount(guid, char, percent)
    discounts[char .. guid] = Int(percent, 5, 25, 10)
    Tell({ kind = "info", text = string.format("%s: скидка %d%% на следующую сделку.", NameOf(guid), discounts[char .. guid]) })
end
Ext.Osiris.RegisterListener("RequestTrade", 4, "after", function(char)
    tradeStart[Bare(char)] = Osi.UserGetGold(char)
end)
Ext.Osiris.RegisterListener("TradeEnds", 2, "after", function(char, trader)
    char, trader = Bare(char), Bare(trader)
    local percent, before = discounts[char .. trader], tradeStart[char]
    tradeStart[char] = nil
    RememberTrade(trader, char, before and before - (Osi.UserGetGold(char) or before) or 0)
    local spent = percent and before and before - (Osi.UserGetGold(char) or before) or 0
    local back = spent * (percent or 0) // 100
    if back > 0 then
        discounts[char .. trader] = nil
        Osi.UserAddGold(char, back)
        Tell({ kind = "info", text = "Скидка: возвращено " .. back .. " зм." })
    end
end)

function GiveStatus(char, id, turns)
    if not MASTER_STATUS[id] or not Ext.Stats.Get(id, nil, false) then return end
    Osi.ApplyStatus(char, id, 6 * Int(turns, 1, 3, 1), 1)
end

-- Поручения: только такие, выполнение которых мод видит сам.
function AddQuest(q, char)
    local quests = Vars().quests
    if type(q) ~= "table" or type(q.title) ~= "string" or #quests >= 3 then return end
    local quest = { title = Cut(q.title, 160), reward = Int(q.reward, 5, 40 * math.max(1, Osi.GetLevel(char) or 1), 20) }
    if q.type == "kill" then
        quest.type, quest.left = "kill", Int(q.count, 1, 10, 3)
    elseif q.type == "talk" then
        for _, n in ipairs(Near(char, 60)) do
            if type(q.target) == "string" and Lower(NameOf(n.guid)) == Lower(q.target) then quest.target = n.guid end
        end
        if not quest.target then return end
        quest.type = "talk"
    else
        return
    end
    table.insert(quests, quest)
    Tell({ kind = "master", name = "Поручение", text = string.format("%s. Награда: %d зм.", quest.title, quest.reward) })
end

function QuestProgress(kind, target)
    local quests = Vars().quests
    for i = #quests, 1, -1 do
        local q, done = quests[i], false
        if q.type == kind then
            if kind == "kill" then
                q.left = q.left - 1
                done = q.left <= 0
            else
                done = q.target == target
            end
        end
        if done then
            table.remove(quests, i)
            Osi.PartyAddGold(Osi.GetHostCharacter(), q.reward)
            Deed(Osi.GetHostCharacter(), "Поручения", "выполняет поручение: " .. q.title, true)
            Tell({ kind = "master", name = "Поручение выполнено", text = string.format("%s. Получено %d зм.", q.title, q.reward) })
        end
    end
end
