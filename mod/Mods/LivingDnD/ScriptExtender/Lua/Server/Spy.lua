-- Подслушивание. Враг, услышавший важное, идёт докладывать своим, и его можно перехватить.
local HEAR_MS, REPORT_MS = 12000, 20000
local ECO_HEAR_MS, ECO_EVERY_MS, ECO_WORDS = 30000, 120000, 8 -- в экономном режиме шпион сначала копит услышанное
local lastSpy = -math.huge
local spies, reports = {}, {}

local function worthThinking(s)
    if not Economy() then return true end
    local words = 0
    for _, l in ipairs(s.lines) do for _ in string.gmatch(l.text, "%S+") do words = words + 1 end end
    return words >= ECO_WORDS and Now() - lastSpy >= math.max(ECO_EVERY_MS, RareMs())
end

function Overhear(char, heard, partner, text)
    local line, ears, spy = NameOf(char) .. ": " .. text, 0, nil
    for _, n in ipairs(heard) do
        local g = n.guid
        if g ~= partner and ears < 4 then
            ears = ears + 1
            AddTurn(g, "(подслушано) " .. line)
            if not spy and Yes(Osi.IsEnemy(g, char)) and not Yes(Osi.IsInCombat(g)) and not Vars().truce[g]
                and not reports[g] then spy = g end
        end
    end
    if not spy then return end
    local s = spies[spy] or { since = Now(), lines = {}, chars = {} }
    spies[spy] = s
    if #s.lines < 10 then
        table.insert(s.lines, { name = NameOf(char), text = text })
        table.insert(s.chars, char)
    end
end

function FlushSpies()
    for g, s in pairs(spies) do
        if Now() - s.since > (Economy() and ECO_HEAR_MS or HEAR_MS) and not Waiting[g] and not Pending[g] then
            spies[g] = nil
            if CanTalk(g) and not Yes(Osi.IsInCombat(g)) and not Vars().truce[g] and worthThinking(s) then
                lastSpy = Now()
                AskNpc(g, { lines = s.lines, chars = s.chars }, { kind = "overheard" })
            end
        end
    end
    for g, r in pairs(reports) do
        if Yes(Osi.IsDead(g)) or Yes(Osi.IsInCombat(g)) then
            reports[g] = nil
        elseif Now() - r.at > REPORT_MS then
            reports[g] = nil
            local faction, count = Osi.GetFaction(g), 0
            for _, n in ipairs(Near(g, 35)) do
                if Osi.GetFaction(n.guid) == faction then
                    count = count + 1
                    StateOf(n.guid).alert = true
                    AddFact(n.guid, NameOf(g) .. " доложил о чужаках: " .. r.what)
                end
            end
            StateOf(g).alert = true
            if count > 0 then Tell({ kind = "info", text = NameOf(g) .. " предупредил своих. Договориться с ними теперь труднее." }) end
        end
    end
end

function StartReport(g, what, char)
    if reports[g] or what == "" then return end
    reports[g] = { at = Now(), what = what }
    local faction = Osi.GetFaction(g)
    for _, n in ipairs(Near(g, 35)) do
        if Osi.GetFaction(n.guid) == faction then
            if not IsProtected(g) then Osi.CharacterMoveTo(g, n.guid, "Run", "") end
            break
        end
    end
    -- внимательный герой замечает лазутчика и успевает его остановить
    if Osi.Random(20) + 1 + (tonumber(Osi.CalculatePassiveSkill(char, "Perception")) or 10) - 10 >= 12 then
        Tell({ kind = "info", text = NameOf(char) .. " замечает: " .. NameOf(g) .. " подслушал вас и спешит к своим!" })
    end
end
function CancelReport(g)
    if reports[g] then
        reports[g] = nil
        Tell({ kind = "info", text = NameOf(g) .. " никому ничего не расскажет." })
    end
end
