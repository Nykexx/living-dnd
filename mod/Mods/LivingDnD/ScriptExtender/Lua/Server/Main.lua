local REPLY_MAX_MS = 75000

local function handle(a)
    local w = a.key and Waiting[a.key]
    if not w or w.id ~= a.req then return end
    Waiting[a.key] = nil
    if a.error then
        Log("ИИ: " .. tostring(a.error))
        Tell({ kind = "info", text = "ИИ не ответил: " .. Cut(tostring(a.error), 200) })
    elseif a.key == "master" then
        HandleMaster(w, a)
    else
        HandleNpc(a.key, w, a)
    end
end

Ext.Events.SessionLoaded:Subscribe(function()
    Vars()
    Every(250, function()
        for _, a in ipairs(Answers.poll()) do handle(a) end
        for key, w in pairs(Waiting) do
            if Now() - w.at > REPLY_MAX_MS then
                Waiting[key] = nil
                Log("нет ответа от программы-спутника. Она запущена у хоста?")
                Tell({ kind = "info", text = "Нет ответа. Программа-спутник запущена у хоста?" })
            end
        end
        FlushTalks()
        FlushMaster()
        FlushSpies()
    end)
    Every(4000, SearchCorpses)
    Every(6000, NoticeHeroes)
    Every(2000, GuardPrisoners)
    Every(5000, function() -- очнулся сам: снова обычный NPC
        for g in pairs(Vars().roused) do if not DownState(g) then Vars().roused[g] = nil end end
    end)
    Every(120000, function() -- со временем NPC остывают
        for _, s in pairs(Vars().npc) do
            s.tension = math.max(0, s.tension - 1)
            if s.tension < WARN_AT then s.warned = false end
        end
    end)
    Log("мод запущен")
end)

local function nearest()
    local n = Near(Bare(Osi.GetHostCharacter()), RADIUS.shout)[1]
    if not n then Log("рядом никого") end
    return n and n.guid
end
Ext.RegisterConsoleCommand("dnd_info", function()
    local g = nearest()
    if not g then return end
    local s, host = StateOf(g), Bare(Osi.GetHostCharacter())
    Log(string.format("%s | %s | %s | защищён: %s | напряжение %d | отношение %d (в игре %s)", NameOf(g), g, TemplateName(g),
        tostring(IsProtected(g)), s.tension, Attitude(g, host), tostring(Osi.GetAttitudeTowardsPlayer(g, host))))
    for _, f in ipairs(s.facts) do Log("  помнит: " .. f) end
end)
Ext.RegisterConsoleCommand("dnd_protect", function(_, value)
    local g = nearest()
    if not g then return end
    Vars().protect[g] = value ~= "off"
    Log(NameOf(g) .. " защищён: " .. tostring(IsProtected(g)))
end)
Ext.RegisterConsoleCommand("dnd_boss", function(_, value)
    local g = nearest()
    if not g then return end
    Vars().boss[g] = value ~= "off"
    Log(NameOf(g) .. " босс: " .. tostring(IsBoss(g)))
end)
Ext.RegisterConsoleCommand("dnd_peace", function() -- аварийный выход из боя
    local g = nearest()
    if g then Truce(g) end
end)
Ext.RegisterConsoleCommand("dnd_master", function(_, value)
    Vars().masterSilent = value == "off"
    Log("мастер сам рассказывает: " .. tostring(value ~= "off"))
end)
Ext.RegisterConsoleCommand("dnd_economy", function(_, value)
    Vars().economy = value ~= "off"
    Log("экономный режим: " .. tostring(Economy()))
end)
Ext.RegisterConsoleCommand("dnd_rare", function(_, minutes)
    Vars().rare = math.max(0, math.min(120, tonumber(minutes) or 8))
    Log("мир сам заговаривает не чаще, чем раз в " .. Vars().rare .. " мин")
end)
Ext.RegisterConsoleCommand("dnd_swear", function(_, value)
    Vars().noSwear = value == "off"
    Log("мат в выкриках: " .. tostring(value ~= "off"))
end)
Ext.RegisterConsoleCommand("dnd_jail", function() MarkCell(Bare(Osi.GetHostCharacter())) end)
Ext.RegisterConsoleCommand("dnd_free", function()
    for char in pairs(Vars().jail) do Release(char, "амнистия") end
end)
Ext.RegisterConsoleCommand("dnd_journal", function()
    for _, j in pairs(Vars().journal) do
        Log("Журнал: " .. j.name)
        for kind, n in pairs(j.counts) do Log("  " .. kind .. ": " .. n) end
        for i = math.max(1, #j.log - 20), #j.log do Log("  " .. j.log[i].text) end
    end
end)
Ext.RegisterConsoleCommand("dnd_forget", function()
    PersistentVars.npc, PersistentVars.rumors, PersistentVars.quests, PersistentVars.story, PersistentVars.journal = {}, {}, {}, {}, {}
    Log("память очищена")
end)
