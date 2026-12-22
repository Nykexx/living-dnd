local SPEAKING_MAX_MS, GATHER_MS, GATHER_MAX_MS = 25000, 1200, 12000
local ADDRESS_RADIUS = 6 -- дальше обычная речь не считается обращением, её можно только подслушать

-- Обращение по имени: "Астариона", "Астарион, ..." Последняя буква отброшена из-за падежей.
local function isNamed(text, guid)
    local first = string.match(Lower(NameOf(guid)), "^[^%s]+")
    local len = first and utf8.len(first) or 0
    if len < 3 then return false end
    -- распознавание путает окончания ("Астарен"), сравниваем начало имени
    if len >= 5 then first = string.sub(first, 1, utf8.offset(first, math.min(len, 6)) - 1) end
    return string.find(" " .. text, "[%s%p]" .. first:gsub("%p", "%%%0")) ~= nil
end

local function choosePartner(char, heard, text, loud)
    text = Lower(text)
    for _, n in ipairs(heard) do if isNamed(text, n.guid) then return n end end
    if FocusActive() and not (Focus.hail and not IsRetort(text)) then -- вся группа в одном разговоре
        for _, n in ipairs(heard) do if n.guid == Focus.npc then return n end end
    end
    for _, n in ipairs(heard) do
        -- спутники всегда рядом, поэтому без имени уступают слово остальным
        local close = n.dist <= ADDRESS_RADIUS or loud == "shout" or Yes(Osi.IsInCombat(n.guid))
        if close and not COMPANIONS[n.guid] and Yes(Osi.HasLineOfSight(n.guid, char))
            and (not Economy() or loud == "shout" or IsOpening(text, n.guid) or JustBarked(n.guid) and IsRetort(text)) then return n end
    end
    return nil
end

Channels.Speech:SetHandler(function(d, user)
    local uid = (user & 0xffff0000) | 1
    local char = Bare(Osi.GetCurrentCharacter(uid))
    if not char then return end
    if d.confirm then return ConfirmDeal(char) end
    if d.speaking ~= nil then Speaking[uid] = d.speaking and { at = Now(), char = char } or nil end
    if type(d.text) ~= "string" or d.text == "" then return end
    if Yes(Osi.IsSpeakerReserved(char)) then return end -- идёт обычный диалог игры
    if type(d.look) == "string" then Vars().looks[char] = d.look ~= "" and Cut(d.look, 300) or nil end
    local text = Cut(d.text, 1200)
    if ForMaster(char, text) then return end

    local heard = Near(char, RADIUS[d.loud] or RADIUS.normal)
    local npc = choosePartner(char, heard, text, d.loud)
    Overhear(char, heard, npc and npc.guid, text)
    if not npc then return end
    local talk = Pending[npc.guid] or { lines = {}, chars = {}, first = Now() }
    if not FocusActive() then
        SetFocus(npc.guid)
    elseif Focus.npc ~= npc.guid and not Pending[npc.guid] then
        -- кто стоит далеко от общего разговора, ждёт его паузы; кто рядом, сменит собеседника сразу после ответа
        talk.wait = not Within(char, Focus.npc, RADIUS.normal)
        Tell({ kind = "info", text = "Сейчас говорит " .. NameOf(Focus.npc) .. ". " .. NameOf(npc.guid) .. " ответит следом." })
    elseif Focus.npc == npc.guid then
        Focus.at, Focus.hail = Now(), nil
    end
    Pending[npc.guid] = talk
    talk.at, talk.dist = Now(), npc.dist
    if #talk.lines < 12 then
        table.insert(talk.lines, { name = NameOf(char), text = text, loud = d.loud })
        table.insert(talk.chars, char)
    end
end)

local function describe(guid, char)
    local s = StateOf(guid)
    local d = Osi.GetDistanceTo(guid, char)
    return {
        name = NameOf(guid), template = TemplateName(guid), race = Osi.GetRace(guid, 1), gender = Osi.GetGender(guid, 1),
        level = Osi.GetLevel(guid), distance = d and math.floor(d), hp = Osi.GetHitpointsPercentage(guid),
        enemy = Yes(Osi.IsEnemy(guid, char)), inCombat = Yes(Osi.IsInCombat(guid)), companion = COMPANIONS[guid] or false,
        trader = Yes(Osi.CanTrade(guid)), protected = IsProtected(guid), boss = IsBoss(guid), alerted = s.alert or false, truce = Vars().truce[guid] or false,
        captive = IsCaptive(guid) or nil, asleep = DownState(guid) == "asleep" or nil,
        tension = s.tension, warned = s.warned, attitude = Attitude(guid, char),
    }
end

-- Действия, доступные NPC прямо сейчас. Всё остальное из ответа ИИ отбрасывается.
local function allowedFor(guid, char, npc, s, kind, extra)
    local success = extra and extra.success
    local a = {}
    if npc.companion or npc.captive then return a end -- пленник только говорит
    if kind == "overheard" then
        a.report = true
    elseif npc.enemy and not npc.truce then
        a.report = kind == "speech" and not npc.inCombat or nil
        if npc.boss then
            a.weaken = success or nil
        else
            a.truce = success or nil
            a.bribe = kind == "speech" or nil
        end
    else
        a.bribe = kind == "speech" or nil
        a.alarm = true
        if npc.trader then a.discount = success or nil end
        if s.case then a.accuse, a.clear = true, true end
        a.arrest = CanArrest(guid, char) or nil
        if kind ~= "event" and IsAdult(guid) and not FineFor(char) then
            local love = LoveOf(guid, char)
            a.flirt = love.refusals < 2 or nil
            -- только после успешного обаяния и настоящей симпатии, не из страха и не за деньги
            a.night = success and not extra.violent and (extra.skill == "Persuasion" or extra.skill == "Performance") and love.points >= 5
                and love.refusals < 2 or nil
        end
    end
    return a
end

function AskNpc(guid, talk, extra)
    local char, s = talk.chars[1], StateOf(guid)
    for _, c in ipairs(talk.chars) do Meet(guid, c) end
    local npc, region = describe(guid, char), Osi.GetRegion(char)
    local kind = extra and extra.kind or "speech"
    local allowed = allowedFor(guid, char, npc, s, kind, extra)
    local req = { kind = kind, region = region, npc = npc, lines = talk.lines, events = EventsNear(guid),
        facts = s.facts, turns = s.turns, rumors = Vars().rumors[region] or {}, seen = s.seen, case = s.case, allowed = {}, others = {},
        trade = npc.trader and s.trade and s.trade[char] or nil,
        romance = allowed.flirt and LoveOf(guid, char) or nil }
    local described = {}
    req.heroes = {}
    for _, c in ipairs(talk.chars) do
        if not described[c] then
            described[c] = true
            table.insert(req.heroes, HeroLook(c))
        end
    end
    for k in pairs(allowed) do table.insert(req.allowed, k) end
    local others = {}
    for _, n in ipairs(Near(guid, RADIUS.normal)) do
        if #req.others < 4 then
            others[NameOf(n.guid)] = n.guid
            table.insert(req.others, NameOf(n.guid))
        end
    end
    for k, v in pairs(extra or {}) do req[k] = v end
    Ask(guid, req, { talk = talk, allowed = allowed, others = others, success = extra and extra.success, violent = extra and extra.violent, deed = extra and extra.deed })
end

function SayAs(guid, text, mood)
    Tell({ kind = "npc", npc = guid, name = NameOf(guid), gender = Osi.GetGender(guid, 1), race = RaceOf(guid),
        mood = type(mood) == "string" and Cut(mood, 160) or nil, text = Cut(text, 1500) })
end

local function act(guid, char, a, w)
    local action = type(a.action) == "table" and a.action or {}
    local kind = action.type
    if not kind or not w.allowed[kind] then return end
    if kind == "truce" then
        Truce(guid, char)
    elseif kind == "bribe" then
        OfferDeal(guid, char, action.amount, Yes(Osi.IsEnemy(guid, char)) and not IsBoss(guid) and "truce" or "calm")
    elseif kind == "discount" then
        GiveDiscount(guid, char, action.amount)
    elseif kind == "weaken" then
        GiveStatus(guid, "BANE", 2)
        Tell({ kind = "info", text = NameOf(guid) .. " теряет самообладание." })
    elseif kind == "alarm" or kind == "accuse" then
        RaiseAlarm(guid, char, kind == "accuse")
    elseif kind == "arrest" then
        if CanArrest(guid, char) then Arrest(guid, char) end
    elseif kind == "flirt" then
        Flirt(guid, char, action.amount)
    elseif kind == "night" then
        Night(guid, char)
    elseif kind == "clear" then
        StateOf(guid).case = nil
    elseif kind == "report" then
        StartReport(guid, type(a.remember) == "string" and a.remember or "", char)
    end
end

-- Бросок против NPC, после которого он отвечает на исход. extra.deed: герой не только говорил, но и действовал.
function CheckAgainst(guid, char, talk, check, extra)
    local harder = StateOf(guid).alert and 4 or 0 -- предупреждён, поэтому верит хуже
    if Yes(Osi.IsInCombat(guid)) and not IsCaptive(guid) then -- в бою уговаривать всё труднее, и не больше трёх раз
        local tries = CombatTries[guid] or 0
        if tries >= 3 then return SayAs(guid, "Хватит болтать!") end
        CombatTries[guid], harder = tries + 1, harder + tries * 2
    end
    local success = RollCheck(char, check, harder)
    AskNpc(guid, talk, { kind = "outcome", success = success, goal = check.goal, skill = check.skill, ability = check.ability,
        deed = extra and extra.deed, violent = extra and extra.violent })
end

function HandleNpc(guid, w, a)
    if Yes(Osi.IsDead(guid)) then return end
    local talk, chars = w.talk, w.talk.chars
    local char = chars[math.floor(tonumber(a.line) or #chars)] or chars[#chars]
    if w.actor then -- за увиденное отвечает тот, кто это сделал, и только если это игрок
        if Yes(Osi.IsPlayer(w.actor)) then char = w.actor else a.severity = 0 end
    end
    if #talk.lines > 0 and w.kind ~= "overheard" and Focus.npc == guid then
        Focus.at = Now()
        for _, p in pairs(Partner) do p.at = Now() end
    end

    if w.kind == "speech" and type(a.check) == "table" and SKILLS[a.check.skill] then
        return CheckAgainst(guid, char, talk, a.check, w)
    end

    local say = tostring(a.say or "")
    if w.kind == "speech" and a.ignore == true then -- игроки говорят между собой
        for _, l in ipairs(talk.lines) do AddTurn(guid, "(подслушано) " .. l.name .. ": " .. l.text) end
        if Focus.npc == guid then -- одна реплика в сторону разговор не обрывает
            Focus.ignored = Focus.ignored + 1
            if Focus.ignored >= 2 then ClearFocus() end
        end
        if w.allowed.report then act(guid, char, a, w) end
        return
    end
    if say ~= "" then SayAs(guid, say, a.mood) end
    if Focus.npc == guid and w.kind ~= "overheard" then Focus.ignored = 0 end
    if w.kind == "overheard" then return act(guid, char, a, w) end
    for _, l in ipairs(talk.lines) do AddTurn(guid, l.name .. ": " .. l.text) end
    AddTurn(guid, NameOf(guid) .. ": " .. say)
    local known = StateOf(guid)
    known.talked = known.talked or {}
    if #talk.lines > 0 then for _, c in ipairs(chars) do known.talked[c] = true end end
    local wasHot = StateOf(guid).warned
    if w.success then a.severity, a.immediate = math.min(tonumber(a.severity) or 0, 1), false end -- убедили или запугали: не бросается
    if type(a.remember) == "string" and a.remember ~= "" then
        AddFact(guid, a.remember)
        if a.rumor == true then AddRumor(Osi.GetRegion(char), a.remember) end
    end
    ApplyMood(guid, char, a.severity, a.immediate == true)
    act(guid, char, a, w)
    if w.success then
        CancelReport(guid)
        ReleaseBy(guid, char)
        local s = StateOf(guid)
        -- уже готов был напасть, но его уговорили или запугали
        if wasHot and not Vars().truce[guid] and not IsBoss(guid) and not Yes(Osi.IsInCombat(guid)) then
            s.tension, s.warned = 0, false
            Deed(char, "Мирные исходы", "гасит ссору: " .. NameOf(guid), true)
            PeaceXp({ guid }, "Ссора улажена")
        end
    end
    if w.kind == "speech" then
        QuestProgress("talk", guid)
        AddQuest(a.quest, char)
    end
    if #talk.lines > 0 and Focus.npc == guid and IsFarewell(Lower(talk.lines[#talk.lines].text)) then ClearFocus() end
    local i = a.interject
    local other = type(i) == "table" and w.others[i.name]
    if other and type(i.say) == "string" and i.say ~= "" and CanTalk(other)
        and (RareMs() == 0 or MayInterject()) then
        SayAs(other, i.say)
        AddTurn(other, NameOf(other) .. ": " .. i.say)
    end
end

local function someoneSpeakingNear(guid)
    for uid, s in pairs(Speaking) do
        if Now() - s.at > SPEAKING_MAX_MS then
            Speaking[uid] = nil
        elseif Within(s.char, guid, RADIUS.shout) then
            return true
        end
    end
    return false
end

local QUEUE_QUIET_MS, QUEUE_MAX_MS = 15000, 45000
function FlushTalks()
    local busy, best = DialogBusy() or NativeDialog(), nil
    for guid, talk in pairs(Pending) do
        if Yes(Osi.IsDead(guid)) then
            Pending[guid] = nil
        elseif Now() - talk.at > QUEUE_MAX_MS then
            Pending[guid] = nil
            Tell({ kind = "info", text = NameOf(guid) .. " не дождался и занялся своими делами." })
        elseif not busy and not Waiting[guid]
            and ((Now() - talk.at > GATHER_MS and not someoneSpeakingNear(guid)) or Now() - talk.first > GATHER_MAX_MS) -- вчетвером тишины можно и не дождаться
            and not (talk.wait and Focus.npc ~= guid and FocusActive(QUEUE_QUIET_MS))
            and (not best or talk.first < Pending[best].first) then
            best = guid
        end
    end
    if not best then return end
    local talk = Pending[best]
    Pending[best] = nil
    if Focus.npc ~= best then SetFocus(best) end
    AskNpc(best, talk)
end
