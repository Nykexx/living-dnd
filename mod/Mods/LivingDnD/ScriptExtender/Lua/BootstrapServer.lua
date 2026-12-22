Ext.Require("Shared.lua")
PersistentVars = {}
Ext.Require("Server/Core.lua")    -- состояние, память, кто рядом
Ext.Require("Server/Effects.lua") -- бой, перемирие, сделки, поручения, броски
Ext.Require("Server/Focus.lua") -- один диалог на группу
Ext.Require("Server/Economy.lua") -- выкрики без ИИ
Ext.Require("Server/Society.lua") -- расы, внешность, арест, ухаживания
Ext.Require("Server/Spy.lua")     -- подслушивание и доклады
Ext.Require("Server/Talk.lua")    -- разговоры с NPC
Ext.Require("Server/Master.lua")  -- ИИ-мастер
Ext.Require("Server/World.lua")   -- события мира, трупы, расследования
Ext.Require("Server/Main.lua")    -- цикл и команды консоли
