-- ИИ-мастер пишет текстом и не трогает рассказчика игры.
local lastStory = -math.huge
local STORY_EVERY_MS, ECO_STORY_MS = 300000, 1800000

local function request(char, kind, extra)
    local near = {}
    for _, n in ipairs(Near(char, 30)) do if #near < 10 then table.insert(near, NameOf(n.guid)) end end
    local quests = {}
    for _, q in ipairs(Vars().quests) do table.insert(quests, q.title) end
    local req = { kind = kind, region = Osi.GetRegion(char), hero = NameOf(char), level = Osi.GetLevel(char), near = near,
        events = EventsNear(char), quests = quests, story = Vars().story or {}, journal = JournalOf(char, 15), inCombat = Yes(Osi.IsInCombat(char)) }
    for k, v in pairs(extra or {}) do req[k] = v end
    req.look = HeroLook(char)
    Ask("master", req, { char = char, text = req.text, success = req.success })
end

-- "Мастер, я хватаю его за шиворот" (пауза) "и говорю: кого ты обмануть пытаешься?" Это одна заявка, собираем её целиком.
local DRAFT_MS, TARGET_RADIUS = 1800, 10
local drafts, asked = {}, {}

-- "Запугиваю через силу" без описания: бросок надо отыграть. Просим сразу, без ИИ, и ждём продолжения.
local function isBare(text)
    local words = 0
    for _ in string.gmatch(text, "%S+") do words = words + 1 end
    if words > 5 then return false end
    for _, w in ipairs({ "через", "запуг", "убежд", "обман", "проверк" }) do
        if string.find(Lower(text), w, 1, true) then return true end
    end
    return false
end

function ForMaster(char, text)
    local w = Waiting.master
    if drafts[char] then
        drafts[char].text, drafts[char].at = Cut(drafts[char].text .. " " .. text, 1200), Now()
        return true
    end
    if asked[char] and Now() - asked[char].at < 30000 then -- ответ на "опиши, что ты делаешь"
        drafts[char] = { text = Cut(asked[char].text .. ": " .. text, 1200), at = Now() }
        asked[char] = nil
        return true
    end
    asked[char] = nil
    local first = string.match(Lower(text), "^[%s%p]*([^%s%p]+)")
    if first ~= "мастер" and first ~= "ведущий" and first ~= "дм" then
        if w and w.char == char and w.kind == "master" then -- договаривает, пока мастер думает
            w.more = Cut((w.more or "") .. " " .. text, 600)
            return true
        end
        return false
    end
    if w then Tell({ kind = "info", text = "Мастер ещё думает..." }) end
    drafts[char] = { text = text, at = Now() }
    return true
end

local function stillSpeaking(char)
    for _, s in pairs(Speaking) do if s.char == char and Now() - s.at < 25000 then return true end end
    return false
end
function FlushMaster()
    if DialogBusy() then return end
    for char, d in pairs(drafts) do
        if Now() - d.at > DRAFT_MS and not stillSpeaking(char) then
            drafts[char] = nil
            if isBare(d.text) then
                asked[char] = { text = d.text, at = Now() }
                return Tell({ kind = "master", name = "Мастер", text = "Отыграй это: что именно ты делаешь и что говоришь?" })
            end
            local targets, list = {}, {}
            for _, n in ipairs(Near(char, TARGET_RADIUS, true)) do
                local name = NameOf(n.guid)
                if #list < 8 and not targets[name] then
                    targets[name] = n.guid
                    local p = Partner[char]
                    table.insert(list, { name = name, race = RaceOf(n.guid), talking = p and p.npc == n.guid or nil,
                        enemy = Yes(Osi.IsEnemy(n.guid, char)) or nil, state = DownState(n.guid) })
                end
            end
            request(char, "master", { text = d.text, targets = list })
            Waiting.master.targets = targets
            return
        end
    end
end

-- Заявка направлена на NPC: мастер описал действие, дальше бросок и живой ответ самого NPC.
local function actOn(guid, w, a)
    local char, violent = w.char, a.violent == true
    if not Within(char, guid, TARGET_RADIUS + 5) or Yes(Osi.IsDead(guid)) then return end
    if violent and IsChild(guid) then return Tell({ kind = "master", name = "Мастер", text = "Нет. Детей в этой игре не трогают." }) end
    if type(a.say) == "string" and a.say ~= "" then Tell({ kind = "master", name = "Мастер", text = Cut(a.say, 700) }) end
    if DownState(guid) then Vars().roused[guid] = true end
    SetFocus(guid)
    Pending[guid] = nil
    if violent then Violence(guid, char) end
    local talk = { lines = { { name = NameOf(char), text = Cut(w.text .. (w.more or ""), 1500), deed = true } }, chars = { char } }
    local extra = { deed = true, violent = violent or nil }
    if type(a.check) == "table" and SKILLS[a.check.skill] then return CheckAgainst(guid, char, talk, a.check, extra) end
    AskNpc(guid, talk, extra)
end

function MasterStory(what)
    if Vars().masterSilent or Waiting.master or not MayInitiate() or Now() - lastStory < (Economy() and ECO_STORY_MS or STORY_EVERY_MS) then return end
    local char = Bare(Osi.GetHostCharacter())
    if not char or Yes(Osi.IsSpeakerReserved(char)) then return end
    lastStory = Now()
    Initiated()
    request(char, "narrate", { text = what })
end

function HandleMaster(w, a)
    local target = w.kind == "master" and type(a.target) == "string" and w.targets and w.targets[a.target]
    if target then return actOn(target, w, a) end
    if w.kind == "master" and type(a.check) == "table" and SKILLS[a.check.skill] then
        local success = RollCheck(w.char, a.check)
        request(w.char, "master_outcome", { text = w.text, success = success, skill = a.check.skill, ability = a.check.ability, goal = a.check.goal })
        return
    end
    local text = Cut(tostring(a.say or ""), 2500)
    Tell({ kind = "master", name = "Мастер", text = text })
    local v = Vars()
    v.story = v.story or {}
    table.insert(v.story, Cut(text, 300))
    while #v.story > 6 do table.remove(v.story, 1) end
    if w.kind == "narrate" then return end
    if type(a.status) == "table" then GiveStatus(w.char, a.status.id, a.status.turns) end
    if a.escape == true and w.success then Release(w.char, "удачный побег") end
    AddQuest(a.quest, w.char)
end

Ext.Osiris.RegisterListener("LevelGameplayStarted", 2, "after", function() MasterStory("Герои прибывают в новое место") end)
Ext.Osiris.RegisterListener("LongRestFinished", 0, "after", function() MasterStory("Герои просыпаются после долгого отдыха") end)
Ext.Osiris.RegisterListener("CombatEnded", 1, "after", function()
    CombatTries = {}
    MasterStory("Бой только что закончился")
end)
