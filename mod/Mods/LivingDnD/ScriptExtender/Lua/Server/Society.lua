-- Общество: расы, внешность, арест и ухаживания.

-- Расы -----------------------------------------------------------------------
local RACES = { "halfelf", "halforc", "halfling", "drow", "duergar", "tiefling", "githyanki", "dragonborn", "gnome", "goblin",
    "dwarf", "elf", "human" } -- порядок важен: halfelf раньше elf
local SMALL = { halfling = true, gnome = true, dwarf = true }
function RaceOf(guid)
    local raw = string.lower(tostring(Osi.GetRace(guid, 1) or "")):gsub("[^%a]", "")
    for _, r in ipairs(RACES) do if string.find(raw, r, 1, true) then return r end end
    return nil
end
local FEARED = { drow = -2, goblin = -2, duergar = -2, tiefling = -1, halforc = -1, githyanki = -1 }
function RaceBias(npc, hero)
    if not npc or not hero then return 0 end
    if npc == hero then return npc == "human" and 0 or 2 end
    if SMALL[npc] and SMALL[hero] then return 2 end -- маленькие держатся вместе
    if npc == "githyanki" then return -2 end
    if npc == "goblin" then return -1 end
    if (npc == "elf" and hero == "dwarf") or (npc == "dwarf" and hero == "elf") then return -1 end
    return FEARED[hero] or 0
end
-- Первая встреча: отношение сдвигается из-за расы, у торговцев вместе с ним и цены.
function Meet(guid, char)
    local s = StateOf(guid)
    s.met = s.met or {}
    if s.met[char] or COMPANIONS[guid] then return end
    s.met[char] = true
    ChangeAttitude(guid, char, RaceBias(RaceOf(guid), RaceOf(char)))
end

-- Внешность ------------------------------------------------------------------
function IsNaked(char)
    local ok, naked = pcall(function()
        return not Osi.GetEquippedItem(char, Osi.GetArmourSet(char) == 1 and "VanityBody" or "Breast")
    end)
    return ok and naked == true
end

local HAIL_EVERY_MS = 120000
local lastHail = -HAIL_EVERY_MS
-- Прохожие сами замечают героев: голого всегда, остальных изредка и по одному разу.
local function notice(onlyNaked)
    for _, row in ipairs(Osi.DB_Players:Get(nil)) do
        local char = Bare(row[1])
        if IsControlled(char) and not Yes(Osi.IsInCombat(char)) and not Yes(Osi.IsSpeakerReserved(char)) and not Vars().jail[char] then
            local naked = IsNaked(char)
            if naked == onlyNaked and (naked or Now() - lastHail >= HAIL_EVERY_MS) then
                for _, n in ipairs(Near(char, 6)) do
                    local g, key = n.guid, (naked and "naked" or "hail") .. char
                    local s = StateOf(g)
                    s.noticed = s.noticed or {}
                    if not COMPANIONS[g] and not s.noticed[key] and (MayInitiate() or (naked and CanArrest(g, char))) and not Yes(Osi.IsEnemy(g, char)) and not Yes(Osi.IsInCombat(g))
                        and Yes(Osi.HasLineOfSight(g, char)) then
                        local what = naked and (NameOf(char) .. " расхаживает при всех без одежды")
                            or ("мимо проходит " .. NameOf(char) .. ", и NPC сам его окликает, зацепившись за внешность")
                        local eco = Economy()
                        if eco then
                            if naked then BarkNaked(g, char) else BarkHail(g, char) end
                            if CanArrest(g, char) then Arrest(g, char) end
                        end
                        if eco then Initiated() end
                        if eco or Comment(g, char, char, { kind = "event", what = what }) then
                            s.noticed[key] = true
                            SetFocus(g, eco)
                            if not naked then lastHail = Now() end
                        end
                        return true
                    end
                end
            end
        end
    end
end
function NoticeHeroes() return not QuietNow() or notice(true) or notice(false) end

-- Арест ----------------------------------------------------------------------
local JAIL_SECONDS, DECIDE_MS, CELL_RADIUS = 180, 30000, 6
local arrests, cells = {}, nil

function IsGuard(guid)
    local t, n = string.lower(TemplateName(guid)), Lower(NameOf(guid))
    for _, w in ipairs({ "guard", "flamingfist", "flaming_fist", "steelwatch" }) do if string.find(t, w, 1, true) then return true end end
    for _, w in ipairs({ "страж", "кулак", "дозорн" }) do if string.find(n, w, 1, true) then return true end end
    return false
end
function CanArrest(guid, char)
    return IsGuard(guid) and not arrests[char] and not Vars().jail[char] and (IsNaked(char) or Vars().wanted[char] ~= nil)
end

-- Камеры хост отмечает сам, один раз на локацию; файл общий для всех сохранений.
local function loadCells()
    if not cells then
        local raw = Ext.IO.LoadFile("LivingDnD/jails.json")
        local ok, data = pcall(Ext.Json.Parse, raw or "{}")
        cells = ok and data or {}
    end
    return cells
end
function MarkCell(char)
    local x, y, z = Osi.GetPosition(char)
    loadCells()[Osi.GetRegion(char)] = { x = x, y = y, z = z }
    Ext.IO.SaveFile("LivingDnD/jails.json", Ext.Json.Stringify(cells))
    Log("камера отмечена: " .. tostring(Osi.GetRegion(char)))
end
local function teleport(char, p) Osi.TeleportToPosition(char, p.x, p.y, p.z, "", 0, 0, 0, 1, 1) end

function Arrest(guid, char)
    local fine = 25 * math.max(1, Osi.GetLevel(char) or 1)
    arrests[char] = { npc = guid, at = Now(), fine = fine }
    Tell({ kind = "info", text = string.format("%s арестован! F7: заплатить штраф %d зм. Или договоритесь за 30 секунд, иначе %s.",
        NameOf(char), fine, loadCells()[Osi.GetRegion(char)] and "тюрьма" or "бой") })
end
function FineFor(char)
    local a = arrests[char] or Vars().jail[char]
    return a and a.fine, a and a.npc
end
function Release(char, why)
    local j = Vars().jail[char]
    if not j and not arrests[char] then return end
    arrests[char], Vars().jail[char], Vars().wanted[char] = nil, nil, nil
    if j and j.back and Osi.GetRegion(char) == j.region then teleport(char, j.back) end
    Tell({ kind = "info", text = NameOf(char) .. " на свободе: " .. why .. "." })
end
function ReleaseBy(guid, char) -- стражника уговорили
    local a = arrests[char] or Vars().jail[char]
    if a and (a.npc == guid or IsGuard(guid)) then Release(char, "стража передумала") end
end

-- Тюрьмы в этой локации нет, штраф не уплачен: стража берётся за оружие.
-- Сюжетный стражник сам не нападает, вместо него это делает обычный, если он рядом.
local function resist(char, guard)
    Vars().wanted[char] = "сопротивление аресту"
    Deed(char, "Сопротивление аресту", "отказывается подчиниться страже", true)
    local fighter = not IsProtected(guard) and guard or nil
    if not fighter then
        for _, n in ipairs(Near(guard, 25)) do
            if IsGuard(n.guid) and not IsProtected(n.guid) then fighter = n.guid break end
        end
    end
    if fighter then
        Tell({ kind = "info", text = NameOf(fighter) .. " хватается за оружие!" })
        StartFight(fighter, char)
    else
        RaiseAlarm(guard, char, false)
        ChangeAttitude(guard, char, -3)
    end
end

local function lockUp(char, a)
    local region, x, y, z = Osi.GetRegion(char), Osi.GetPosition(char)
    local cell = loadCells()[region]
    if not cell then return resist(char, a.npc) end
    Vars().jail[char] = { x = cell.x, y = cell.y, z = cell.z, back = { x = x, y = y, z = z }, region = region,
        left = JAIL_SECONDS, npc = a.npc, fine = a.fine }
    teleport(char, cell)
    Deed(char, "Аресты", "попадает под стражу", true)
    Tell({ kind = "info", text = string.format("%s под стражей на %d минуты. Штраф: F7. Можно уговорить стражника или сказать: "
        .. "\"Мастер, я вскрываю замок\".", NameOf(char), JAIL_SECONDS // 60) })
end

function GuardPrisoners()
    for char, a in pairs(arrests) do
        if Yes(Osi.IsInCombat(char)) or Yes(Osi.IsDead(a.npc)) then
            arrests[char] = nil
            Vars().wanted[char] = "сопротивление аресту"
        elseif Now() - a.at > DECIDE_MS and not Waiting[a.npc] and not Pending[a.npc] then
            arrests[char] = nil
            lockUp(char, a)
        end
    end
    for char, j in pairs(Vars().jail) do
        j.left = j.left - 2
        if Osi.GetRegion(char) ~= j.region then
            Vars().jail[char] = nil
        elseif j.left <= 0 then
            Release(char, "срок отбыт")
        elseif j.left < JAIL_SECONDS - 6 then -- первые секунды идёт телепорт
            local x, y, z = Osi.GetPosition(char)
            if math.sqrt((x - j.x) ^ 2 + (y - j.y) ^ 2 + (z - j.z) ^ 2) > CELL_RADIUS then
                Vars().jail[char] = nil
                Vars().wanted[char] = "побег из-под стражи"
                Deed(char, "Побеги", "сбегает из-под стражи", true)
                if not Yes(Osi.IsDead(j.npc)) and Within(j.npc, char, 30) then RaiseAlarm(j.npc, char, false) end
                Tell({ kind = "info", text = NameOf(char) .. " в бегах! Стража его ищет." })
            end
        end
    end
end

-- Ухаживания -----------------------------------------------------------------
-- Только взрослые гуманоиды. Если признак ребёнка в игре не нашёлся, романы выключены совсем.
local childTags
local function loadChildTags()
    childTags = {}
    for _, id in ipairs(Ext.StaticData.GetAll("Tag")) do
        local tag = Ext.StaticData.Get(id, "Tag")
        if tag and string.find(string.upper(tostring(tag.Name)), "CHILD", 1, true) then childTags[id] = true end
    end
end
function IsChild(guid)
    local ok, child = pcall(function()
        if not childTags then loadChildTags() end
        for _, id in ipairs(Ext.Entity.Get(guid).Tag.Tags) do if childTags[id] then return true end end
        return false
    end)
    local n = Lower(NameOf(guid))
    for _, w in ipairs({ "ребен", "ребён", "дитя", "мальчи", "девоч", "подрост", "малыш", "сирот" }) do
        if string.find(n, w, 1, true) then return true end
    end
    return ok and child
end
-- Рукоприкладство видят: жертва и очевидцы это запомнят, а стража начнёт искать виновника.
function Violence(guid, char)
    local what = NameOf(char) .. " силой выбивает своё из " .. NameOf(guid)
    ChangeAttitude(guid, char, -3)
    AddFact(guid, NameOf(char) .. " применял ко мне силу")
    LoveOf(guid, char).points = 0
    AddEvent(what, guid)
    Deed(char, "Допросы с пристрастием", "применяет силу: " .. NameOf(guid), true)
    for _, n in ipairs(Near(guid, 15)) do
        local g = n.guid
        if not COMPANIONS[g] and not Yes(Osi.IsEnemy(g, char)) and Yes(Osi.HasLineOfSight(g, guid)) then
            AddFact(g, "Своими глазами видел: " .. what)
            ChangeAttitude(g, char, -1)
            if IsGuard(g) and not Yes(Osi.IsEnemy(guid, char)) then Vars().wanted[char] = "нападение на жителя" end
        end
    end
end

function IsAdult(guid)
    local ok, adult = pcall(function()
        if not childTags then loadChildTags() end
        if next(childTags) == nil or not RaceOf(guid) then return false end
        for _, id in ipairs(Ext.Entity.Get(guid).Tag.Tags) do if childTags[id] then return false end end
        local t, n = string.lower(TemplateName(guid)), Lower(NameOf(guid))
        for _, w in ipairs({ "child", "kid", "boy", "girl", "teen", "baby" }) do if string.find(t, w, 1, true) then return false end end
        for _, w in ipairs({ "ребен", "дитя", "мальчи", "девоч", "подрост", "малыш", "сирот" }) do
            if string.find(n, w, 1, true) then return false end
        end
        return true
    end)
    return ok and adult == true
end

local NIGHTS = { "Дверь закрывается, свеча гаснет. Об остальном этой ночью знают только двое. Утром на подушке остаётся тёплый след и чужая лента.",
    "Смех стихает за ширмой, и мир деликатно отворачивается. На рассвете кто-то тихо собирает разбросанные сапоги.",
    "Ставни закрыты, вино недопито. Наутро партия делает вид, что ничего не слышала." }
function LoveOf(guid, char)
    local s = StateOf(guid)
    s.love = s.love or {}
    s.love[char] = s.love[char] or { points = 0, refusals = 0 }
    return s.love[char]
end
function Flirt(guid, char, amount)
    local l, d = LoveOf(guid, char), Int(amount, -2, 2, 0)
    l.points = Int(l.points + d, 0, 10, 0)
    if d == -2 then l.refusals = l.refusals + 1 end
end
function Night(guid, char)
    local l = LoveOf(guid, char)
    l.nights = (l.nights or 0) + 1
    ChangeAttitude(guid, char, 3)
    AddFact(guid, "Провёл ночь с героем: " .. NameOf(char))
    Deed(char, "Романы", "проводит ночь: " .. NameOf(guid))
    Tell({ kind = "master", name = "Мастер", text = NIGHTS[(l.nights - 1) % #NIGHTS + 1] })
end
