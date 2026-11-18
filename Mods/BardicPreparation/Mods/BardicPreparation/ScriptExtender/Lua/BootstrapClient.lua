Ext.Require("ListMod.lua")
Ext.Require("AMSE_compat.lua")


Ext.Events.StatsLoaded:Subscribe(ModifyLists, { Priority = -100 })
Ext.Events.StatsLoaded:Subscribe(RemoveBardSpellsFromBardSecrets, { Priority = -600 })
