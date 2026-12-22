-- Экономный режим: выкрики готовыми фразами, а ИИ думает только в настоящем разговоре.
function Economy() return Vars().economy ~= false end

local function pick(list) return list[(Osi.Random(#list) or 0) % #list + 1] end
local function female(guid) return string.find(string.lower(tostring(Osi.GetGender(guid, 1))), "^f") ~= nil end

-- {мужская форма, женская форма}
local NICK = {
    halfling = { { "полурослик", "полурослица" }, { "коротышка", "коротышка" }, { "мелкий", "мелкая" } },
    gnome = { { "гном", "гномиха" }, { "мелочь пузатая", "мелочь пузатая" } },
    dwarf = { { "дварф", "дварфийка" }, { "карлик", "карлица" }, { "бочонок", "бочонок" } },
    elf = { { "ушастый", "ушастая" }, { "остроухий", "остроухая" } },
    halfelf = { { "полукровка", "полукровка" }, { "недоэльф", "недоэльфийка" } },
    drow = { { "дроу", "дроу" }, { "паучий выкормыш", "паучья дочка" } },
    duergar = { { "дуэргар", "дуэргарка" }, { "серая рожа", "серая рожа" } },
    tiefling = { { "чёрт рогатый", "чертовка" }, { "хвостатый", "хвостатая" } },
    halforc = { { "клыкастый", "клыкастая" }, { "громила", "громила" } },
    githyanki = { { "жаба", "жаба" }, { "безносый", "безносая" } },
    dragonborn = { { "ящер", "ящерица" }, { "чешуйчатый", "чешуйчатая" } },
    goblin = { { "гоблин", "гоблинша" }, { "сопля зелёная", "сопля зелёная" } },
    human = { { "бродяга", "бродяжка" }, { "чужак", "чужачка" } },
}
local HAIL = { "Эй, %s!", "Слышь, %s!", "Опа, %s!", "%s, поди сюда!", "Чего вылупился, %s?", "%s, под ноги смотри!" }
local HAIL_F = { "Эй, %s!", "Слышь, %s!", "Опа, %s!", "%s, поди сюда!", "Чего вылупилась, %s?", "%s, под ноги смотри!" }
local HAIL_SWEAR = { "Эй, %s, хули тут трёшься?", "Слышь, %s, ты охренел так ходить?", "Ёб твою мать, %s! Напугал, сука!", "%s, свали нахер с дороги!" }
local HAIL_SWEAR_F = { "Эй, %s, хули тут трёшься?", "Слышь, %s, ты охренела так ходить?", "Ёб твою мать, %s! Напугала, сука!", "%s, свали нахер с дороги!" }
local KIND = { "Здорово, %s!", "О, %s! Свои пришли!", "%s, привет! Заходи, не стесняйся!" }
local NAKED = { "Ты где штаны потерял?!", "Прикройся, тут люди ходят!", "Боги, мои глаза!" }
local NAKED_F = { "Ты где одежду потеряла?!", "Прикройся, тут люди ходят!", "Боги, ну и мода пошла!" }
local NAKED_SWEAR = { "Ёб твою мать, оденься!", "Ты бы хоть хер прикрыл, срамота!" }
local NAKED_SWEAR_F = { "Ёб твою мать, оденься!", "Совсем охренела голой ходить?!" }
local KILL = { "Убили! Прямо при всех убили!", "Боги, сколько крови...", "Меня тут не было! Не было!" }
local KILL_SWEAR = { "Твою мать, насмерть!", "Пиздец, это же труп!", "Нихера себе, вот это разделали!" }
local RISE = { "Это же был труп! Клянусь, труп!", "Мёртвые встают! Спаси нас Латандер!" }
local RISE_SWEAR = { "Да ну нахер, он же дохлый был!", "Ёб твою мать, оно встало!" }

local function pool(clean, swear)
    if Vars().noSwear or Osi.Random(2) == 0 then return clean end
    return swear
end
local function capital(s) -- первая буква фразы заглавная, если фраза начинается с прозвища
    local map = { ["а"]="А",["б"]="Б",["в"]="В",["г"]="Г",["д"]="Д",["е"]="Е",["ж"]="Ж",["з"]="З",["и"]="И",["к"]="К",["л"]="Л",["м"]="М",
        ["н"]="Н",["о"]="О",["п"]="П",["р"]="Р",["с"]="С",["т"]="Т",["у"]="У",["х"]="Х",["ч"]="Ч",["ш"]="Ш",["я"]="Я" }
    local first = string.match(s, "^[\1-\127\194-\244][\128-\191]*")
    return first and map[first] and map[first] .. string.sub(s, #first + 1) or s
end

-- Все цепляются к my_look и расе, но знакомый чаще зовёт по имени.
function NickFor(guid, char)
    local s, options = StateOf(guid), {}
    for part in string.gmatch(Vars().looks[char] or "", "[^,;.]+") do
        part = string.match(part, "^%s*(.-)%s*$")
        if part ~= "" and utf8.len(part) and utf8.len(part) <= 20 then
            table.insert(options, Lower(part))
            table.insert(options, Lower(part)) -- своё описание чаще расы
        end
    end
    for _, n in ipairs(NICK[RaceOf(char)] or {}) do table.insert(options, n[female(char) and 2 or 1]) end
    local known = #s.facts > 0 or (s.trade and s.trade[char]) or (s.talked and s.talked[char])
    for _ = 1, known and math.max(1, #options) or 1 do table.insert(options, NameOf(char)) end
    return pick(options)
end

local function bark(guid, text, mood)
    SayAs(guid, text, mood)
    AddTurn(guid, NameOf(guid) .. ": " .. text) -- ИИ будет знать, что NPC уже сказал
end
local barkedAt = {}
function JustBarked(guid) return barkedAt[guid] ~= nil and Now() - barkedAt[guid] < 25000 end
function BarkHail(guid, char)
    barkedAt[guid] = Now()
    local f = female(char)
    local friend = RaceBias(RaceOf(guid), RaceOf(char)) > 0 or Attitude(guid, char) >= 3
    if friend and Osi.Random(2) == 0 then -- свои тоже подкалывают, но через раз
        return bark(guid, capital(string.format(pick(KIND), NameOf(char))), "радостно, громко окликая")
    end
    local list = f and pool(HAIL_F, HAIL_SWEAR_F) or pool(HAIL, HAIL_SWEAR)
    bark(guid, capital(string.format(pick(list), NickFor(guid, char))), "грубо и насмешливо, окликая через улицу")
end
function BarkNaked(guid, char)
    barkedAt[guid] = Now()
    bark(guid, pick(female(char) and pool(NAKED_F, NAKED_SWEAR_F) or pool(NAKED, NAKED_SWEAR)), "в шоке, возмущённо")
end
local lastBark = -math.huge
function BarkEvent(guid, risen)
    if Now() - lastBark < 25000 or not MayInitiate() then return end
    lastBark = Now()
    Initiated()
    bark(guid, pick(risen and pool(RISE, RISE_SWEAR) or pool(KILL, KILL_SWEAR)), "в ужасе, вскрикивая")
end

-- Начало разговора узнаём сами, без ИИ: болтовня игроков между собой запросов не тратит.
local OPENERS = { "эй", "привет", "здравств", "здоров", "здрасьт", "здрасте", "добрый", "доброе", "доброй", "слушай", "послушай", "слышь",
    "скажи", "подскажи", "расскажи", "прости", "извини", "уважаем", "господин", "госпожа", "милейш", "любезн", "красав", "дружище",
    "торгов", "хозяин", "хозяйк", "стражник", "продай", "продаё", "продае", "покажи товар", "что почём", "что почем", "сколько стоит" }
local COMBAT = { "сдава", "сдаё", "сдае", "перемири", "договор", "хватит", "прекрати", "остановись", "остановитесь", "стой", "стойте",
    "опусти оружи", "пощад", "давай поговор", "давайте поговор" }
local RETORT = { "ты", "тебе", "тебя", "чё", "че", "чо", "что", "сам", "сама", "кто", "кому", "иди", "пош", "заткн", "рот", "отвали", "отстан",
    "сука", "бля", "нах", "хули", "да", "нет", "зачем", "куда", "пошёл", "пошел", "пошла", "блять", "блядь", "нахуй", "нахер" }
local function startsWord(text, words, whole)
    text = " " .. text:gsub("%p", " ") .. " "
    for _, w in ipairs(words) do
        if string.find(text, " " .. w .. (whole and #w <= 6 and " " or ""), 1, true) then return true end
    end
    return false
end
-- К NPC можно обратиться по его расе: "слышь, карлик", "чего надо, ушастый?"
local RACE_WORDS = {
    halfling = { "полуросл", "коротыш", "мелк", "карлик" }, gnome = { "гном", "мелочь", "коротыш", "карлик" },
    dwarf = { "дварф", "карлик", "карлиц", "бочонок", "борода" }, elf = { "эльф", "ушаст", "остроух" },
    halfelf = { "полуэльф", "полукров", "недоэльф", "ушаст" }, drow = { "дроу", "паучий", "паучья" },
    duergar = { "дуэргар", "серая рожа", "карлик" }, tiefling = { "тифлинг", "чёрт", "черт", "рогат", "хвостат" },
    halforc = { "полуорк", "орк", "клыкаст", "громил" }, githyanki = { "гитьянк", "жаб", "безнос" },
    dragonborn = { "драконорожд", "ящер", "чешуйчат" }, goblin = { "гоблин", "сопл", "зелён", "зелен" }, human = { "человек", "мужик", "тётк", "тетк" },
}
function IsOpening(text, npc) return startsWord(text, RACE_WORDS[RaceOf(npc)] or {}) or startsWord(text, Yes(Osi.IsInCombat(npc)) and COMBAT or OPENERS) or startsWord(text, OPENERS) end
function IsFarewell(text) return startsWord(text, { "пока ", "бывай", "прощай", "до свидан", "до встречи", "всего добр" }) end
function IsRetort(text) return startsWord(text, RETORT, true) or startsWord(text, OPENERS) end
