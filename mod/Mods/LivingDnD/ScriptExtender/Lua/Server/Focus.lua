-- Одна группа, один диалог: у всех игроков общий собеседник, остальные NPC ждут очереди.
local FOCUS_MS, HAIL_MS, FAR = 60000, 25000, 22
Focus = {}

local function players()
    local out = {}
    for _, row in ipairs(Osi.DB_Players:Get(nil)) do
        local c = Bare(row[1])
        if c and IsControlled(c) then table.insert(out, c) end
    end
    return out
end

function ClearFocus()
    Focus = {}
    for c in pairs(Partner) do Partner[c] = nil end
end
function SetFocus(guid, hail)
    ClearFocus()
    Focus = { npc = guid, at = Now(), hail = hail or nil, ignored = 0 }
    for _, c in ipairs(players()) do
        if Within(c, guid, RADIUS.shout) then Partner[c] = { npc = guid, at = Now(), hail = hail or nil } end
    end
end
-- Идёт ли разговор: последняя реплика была не позже ms назад, собеседник жив и рядом хоть кто-то из группы.
function FocusActive(ms)
    local g = Focus.npc
    if not g or Now() - Focus.at >= math.min(ms or FOCUS_MS, Focus.hail and HAIL_MS or FOCUS_MS) then return false end
    if Yes(Osi.IsDead(g)) then ClearFocus() return false end
    for _, c in ipairs(players()) do if Within(c, g, FAR) then return true end end
    ClearFocus()
    return false
end
function NativeDialog() -- кто-то из группы в обычном диалоге игры
    for _, c in ipairs(players()) do if Yes(Osi.IsSpeakerReserved(c)) then return true end end
    return false
end
function DialogBusy() -- ждём ответа ИИ в разговоре или от мастера; молчаливый шпион не мешает
    for _, w in pairs(Waiting) do if w.kind ~= "overheard" then return true end end
    return false
end
-- Можно ли сейчас кому-то заговорить самому: окликнуть, прокомментировать, начать рассказ.
function QuietNow()
    return not FocusActive(20000) and next(Pending) == nil and not DialogBusy() and not NativeDialog()
end
