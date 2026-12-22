Ext.Require("Shared.lua")

local mic = NewInbox("mic.json")   -- программа -> игра: распознанная речь
local voice = NewOutbox("say.json") -- игра -> программа: что озвучить
local muted, windowOn = false, true
local queue, shownAt = {}, nil
local window, body, heard, button

local function now() return Ext.Timer.MonotonicTime() end

local function buildWindow()
    window = Ext.IMGUI.NewWindow("Living DnD")
    window:SetSize({ 720, 230 }, "FirstUseEver")
    window:SetPos({ 600, 60 }, "FirstUseEver")
    body = window:AddText("")
    body.TextWrapPos = 0
    heard = window:AddText("")
    heard.TextWrapPos = 0
    button = window:AddButton("Далее")
    button.OnClick = function() Advance() end
    window.Open = false
end

local function render()
    if not windowOn then return end
    if not window then
        local ok, err = pcall(buildWindow)
        if not ok then
            windowOn = false
            Ext.Utils.PrintError("[LivingDnD] окно недоступно: " .. tostring(err))
            return
        end
    end
    local line = queue[1]
    window.Open = line ~= nil
    if line then body.Label = line.text end
end

function Advance()
    table.remove(queue, 1)
    shownAt = queue[1] and now() or nil
    render()
end

local function show(text, wait)
    table.insert(queue, { text = text, wait = wait })
    if #queue == 1 then shownAt = now() end
    render()
end

Channels.Say:SetHandler(function(d)
    if d.roll then show(d.roll, false) end
    if d.kind == "info" then Ext.Utils.Print("[LivingDnD] " .. tostring(d.text)) end
    if d.text and d.text ~= "" then
        show((d.name and (d.name .. ": ") or "") .. d.text, d.kind == "master")
        if d.kind == "npc" then
            voice.send({ name = d.name, text = d.text, npc = d.npc, gender = d.gender, race = d.race, mood = d.mood })
        end
    end
end)

Every(200, function()
    for _, m in ipairs(mic.poll()) do
        if not muted then
            Channels.Speech:SendToServer({ speaking = m.speaking, text = m.text, loud = m.loud, look = m.look })
            if m.text and heard then heard.Label = "Вы: " .. m.text end
        end
    end
    -- реплики NPC листаются сами, текст мастера ждёт кнопку
    local line = queue[1]
    if line and shownAt and not line.wait then
        local need = 3000 + 55 * (utf8.len(line.text) or #line.text)
        if now() - shownAt > need then Advance() end
    end
end)

Ext.Events.KeyInput:Subscribe(function(e)
    if e.Repeat or tostring(e.Event) ~= "KeyDown" then return end
    local key = tostring(e.Key)
    if key == "F9" then
        muted = not muted
        -- если замолчали посреди фразы, NPC не должны ждать её конца
        if muted then Channels.Speech:SendToServer({ speaking = false }) end
        show(muted and "Вне роли: NPC вас не слышат (F9)" or "В роли: NPC вас слышат (F9)", false)
    elseif key == "F7" then
        Channels.Speech:SendToServer({ confirm = true })
    elseif key == "F10" then
        windowOn = not windowOn
        if window then window.Open = false end
        render()
    end
end)
