---@diagnostic disable: undefined-global
require("Common")

local k_MainHandWeaponResourceUUIDs = {
    "426e484b-755c-4289-b9a0-a4f8d2095ac2", -- Clubs
    "0d49adda-633e-4241-be68-e7832fe797ba", -- Daggers
    "a30a5ead-9838-4a6a-9e52-35e68a2df513", -- Handaxes
    "2f35b457-6efb-4489-bc2f-735ed4be8afc", -- Light Hammers
    "e5137291-d9a2-4ac1-b022-35e011953b19", -- Sickles
    "076340e3-b118-44fc-bf6a-2cdf0a183553", -- Scimitars
    "49605087-04b1-45c3-80e7-05e133f763f8", -- Shortswords
    "7dfaed77-01fe-45c0-b6ac-3c378b7aab6b", -- Hand Crossbows
}

local k_OffHandWeaponResourceUUIDs = {
    "90966b53-71e9-481b-b7a1-f204c8541114", -- Clubs
    "a6d2b8e3-85ff-45cb-ba58-a299e85781af", -- Daggers
    "af9f7ad1-83bd-4e53-8b67-6ecfae95f158", -- Handaxes
    "dade4c22-a092-4464-8c37-a2872d3677d0", -- Light Hammers
    "8fb8af35-afb6-486b-a20a-c2f82e33b356", -- Sickles
    "fc538bc1-7823-498f-b8a3-fa2d0d6ba0ee", -- Scimitars
    "4ebc21ef-7e2f-40a0-8728-7d50a97df9d5", -- Shortswords
    "1f436d1c-bdd0-46b2-90d4-758b0a8fb341", -- Hand Crossbows
}

function CreateOffHandEquipment()
    for listIndex, listID in ipairs(k_MainHandWeaponResourceUUIDs) do
        local mainHandList = Ext.StaticData.Get(listID, "EquipmentList")
        local offHandList = Ext.StaticData.Get(k_OffHandWeaponResourceUUIDs[listIndex], "EquipmentList")

        for _, itemID in ipairs(mainHandList.Items) do
            if not TextStartsWith(itemID, "NONE_") and not TextStartsWith(itemID, "NULL_") then
                local id = itemID .. "_ECC_Proxy_OH"
                local stat = Ext.Stats.Create(id, "Weapon", itemID)

                stat.Slot = string.gsub(stat.Slot, "Main", "Offhand")
                stat:Sync()

                local newList = ConvertFixedStringToTable(offHandList.Items)
                table.insert(newList, id)
                offHandList.Items = newList
            end
        end
    end
end