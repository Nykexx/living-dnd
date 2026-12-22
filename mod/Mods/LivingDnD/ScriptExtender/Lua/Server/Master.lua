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

function ForMaster(char, text)
    local first = string.match(Lower(text), "^[%s%p]*([^%s%p]+)")
    if first ~= "мастер" and first ~= "ведущий" and first ~= "дм" then return false end
    if Waiting.master then
        Tell({ kind = "info", text = "Мастер ещё думает..." })
    else
        request(char, "master", { text = text })
    end
    return true
end

function MasterStory(what)
    if Vars().masterSilent or Waiting.master or Now() - lastStory < (Economy() and ECO_STORY_MS or STORY_EVERY_MS) then return end
    local char = Bare(Osi.GetHostCharacter())
    if not char or Yes(Osi.IsSpeakerReserved(char)) then return end
    lastStory = Now()
    request(char, "narrate", { text = what })
end

function HandleMaster(w, a)
    if w.kind == "master" and type(a.check) == "table" and SKILLS[a.check.skill] then
        local success = RollCheck(w.char, a.check)
        request(w.char, "master_outcome", { text = w.text, success = success, skill = a.check.skill, goal = a.check.goal })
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
