-- Общий код клиента и сервера: сетевые каналы и файловые "почтовые ящики".
Channels = {
    Speech = Ext.Net.CreateChannel(ModuleUUID, "Speech"), -- клиент -> сервер
    Say = Ext.Net.CreateChannel(ModuleUUID, "Say"),       -- сервер -> все клиенты
}

local DIR = "LivingDnD/"
local KEEP = 30

-- Файл ящика: {"session": "...", "msgs": [{"id": 1, ...}, ...]}
-- Хранятся последние KEEP сообщений, читатель помнит последний прочитанный id.
function NewOutbox(name)
    local box = { session = tostring(Ext.Timer.ClockEpoch()) .. "-" .. tostring(Ext.Timer.MonotonicTime()), next = 1, msgs = {} }
    function box.send(msg)
        msg.id = box.next
        box.next = box.next + 1
        table.insert(box.msgs, msg)
        while #box.msgs > KEEP do table.remove(box.msgs, 1) end
        Ext.IO.SaveFile(DIR .. name, Ext.Json.Stringify({ session = box.session, msgs = box.msgs }))
    end
    return box
end

function NewInbox(name)
    local box = { primed = false, last = 0, session = nil, raw = nil }
    function box.poll()
        local raw = Ext.IO.LoadFile(DIR .. name)
        local first = not box.primed
        box.primed = true
        if raw == nil or raw == "" or raw == box.raw then return {} end
        local ok, data = pcall(Ext.Json.Parse, raw)
        if not ok or type(data) ~= "table" or type(data.msgs) ~= "table" then return {} end
        box.raw = raw
        if data.session ~= box.session then
            box.session = data.session
            box.last = 0
        end
        local fresh = {}
        for _, m in ipairs(data.msgs) do
            local id = tonumber(m.id) or 0
            if id > box.last then
                box.last = id
                -- то, что лежало в файле до запуска, уже устарело
                if not first then table.insert(fresh, m) end
            end
        end
        return fresh
    end
    return box
end

function Every(ms, fn)
    local function tick()
        local ok, err = pcall(fn)
        if not ok then Ext.Utils.PrintError("[LivingDnD] " .. tostring(err)) end
        Ext.Timer.WaitForRealtime(ms, tick)
    end
    Ext.Timer.WaitForRealtime(ms, tick)
end

-- string.lower не знает кириллицу.
function Lower(s)
    local out = {}
    for _, c in utf8.codes(s, true) do
        if c >= 0x410 and c <= 0x42F then c = c + 32 elseif c == 0x401 then c = 0x435 elseif c == 0x451 then c = 0x435 end
        table.insert(out, utf8.char(c))
    end
    return string.lower(table.concat(out))
end

-- Обрезка без разрыва кириллического символа посередине.
function Cut(s, n)
    if #s <= n then return s end
    while n > 0 and (string.byte(s, n + 1) & 0xC0) == 0x80 do n = n - 1 end
    return string.sub(s, 1, n)
end
