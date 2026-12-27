Ext.Require("Spells.lua")
Ext.Require("Settings.lua")
Ext.Require("RuleFileParser.lua")
Ext.Require("Utils.lua")


local missing_rule_messages = {
    ["invalid_rule_name"] = "[SpellListFramework]%s is not a valid rule name",
    ["namespace"] = "[SpellListFramework]%s references rule namespace %s not declared in config.",
    ["name"] = "[SpellListFramework]Rule named %s not declared in namespace %s",
    ["missing_mod_provided"] = "[SpellListFramework] missing requested mod provided rule from modid %s named %s",
    ["inactive_rule"] = "[SpellListFramework]Rule named %s from namespace %s is currently inactive due to too few spells",
}

---@param g RuleGroup?
local function TrimRuleGroup(g)
    -- returns nil if there are not enough matching spells loaded
    -- for this to be a meaningful rule.
    if not g then return end

    ---@type Rule[]
    local rule_working_list = {}

    for _, rule in ipairs(g.rules) do
        ---@type string[]
        local spell_working_list = {}

        local seen = {}
        for _, spell_name in ipairs(rule.spells) do
            if seen[spell_name] == nil then
                seen[spell_name] = true
                if CheckSpellExists(spell_name) then
                    table.insert(spell_working_list, spell_name)
                end
            end
        end
        if ArrayRulesMinimum[rule.kind] <= #spell_working_list then
            rule.spells = spell_working_list
            table.insert(rule_working_list, rule)
        end
    end

    if #rule_working_list == 0 then return end
    g.rules = rule_working_list
    return g
end



---@overload fun(config: SLFrameworkUserConfig): fun(): RuleGroup
function ModRulesIterator(config)
    local active = GetEnabledModRules(config)
    local co = coroutine.create(
        function()
            for _, rules in pairs(active) do
                if #rules > 0 then
                    for _, rule in ipairs(rules) do
                        local trimmed_g = TrimRuleGroup(rule)
                        if trimmed_g then
                            coroutine.yield(trimmed_g)
                        end
                    end

                end
            end
        end
    )
    return function()
        local ok, group = coroutine.resume(co)
        if not ok then
            error(group)
        end
        return group
    end
end

---@param config SLFrameworkUserConfig
---@return RuleGroup[]
local function GetActiveRules(config)
    ---@type RuleGroup[]
    local working_table = {}
    ---@type table<string,table<string, RuleGroup>?>
    local loaded_cache = {}
    ---@type table<string, boolean>
    local valid_namespaces = SetFromListValues(config.user_rule_namespaces)

    for _, namespaced_name in ipairs(config.active_user_rules) do
        namespaced_name = Trim(namespaced_name)
        ---@type string?, string?
        local namespace, localname = namespaced_name:match("^([%w]+)%.([%w]+)$")
        if not namespace then
            Ext.Log.PrintError(missing_rule_messages["invalid_rule_name"]:format(namespaced_name))
        else
            if not valid_namespaces[namespace] then
                Ext.Log.PrintWarning(missing_rule_messages["namespace"]:format(namespaced_name, namespace))
            else
                local namespaced_rules = loaded_cache[namespace]

                if not namespaced_rules then
                    namespaced_rules = LoadUserRulesFromFile(namespace)
                    if not namespaced_rules then
                        valid_namespaces[namespace] = nil
                    else
                        loaded_cache[namespace] = namespaced_rules
                    end
                end

                if namespaced_rules then
                    ---@type RuleGroup
                    local g = namespaced_rules[localname]
                    if not g then
                        Ext.Log.PrintWarning(missing_rule_messages["name"]:format(localname, namespace))
                    else
                        local trimmed_g = TrimRuleGroup(g)
                        if trimmed_g then
                            table.insert(working_table, trimmed_g)
                        else
                            Ext.Log.Print(missing_rule_messages["inactive_rule"]:format(localname, namespace))
                        end
                    end
                end
            end
        end
    end

    for rule in ModRulesIterator(config) do
        table.insert(working_table, rule)
    end

    return working_table
end

---@param spell_list string[]
---@return table<string, boolean>
local function GetValidSpellTable(spell_list)
    ---@type table<string, boolean>
    local working_table = {}

    for _, spell in ipairs(spell_list) do
        if CheckSpellExists(spell) then
            working_table[spell] = true
        end
    end

    return working_table
end



---@param spell_table string[]
---@return fun(rg: RuleGroup): boolean
local function GetFilter(spell_table)
    ---@param rg RuleGroup
    ---@return boolean
    local function check_filter(rg)
        local failed_filter = false
        if #rg.spell_filters > 0 then
            for _, filter in ipairs(rg.spell_filters) do
                if filter.kind == "has_all" then
                    for _, spell in ipairs(filter.spells) do
                        if not spell_table[spell] then failed_filter = true end
                    end
                elseif filter.kind == "has_any" then
                    failed_filter = true
                    for _, spell in ipairs(filter.spells) do
                        if spell_table[spell] then failed_filter = false end
                    end
                elseif filter.kind == "has_none" then
                    for _, spell in ipairs(filter.spells) do
                        if spell_table[spell] then failed_filter = true end
                    end
                else
                    error("wtf...")
                end
            end
        end
        return not failed_filter
    end

    return check_filter
end

---@param passive_data ExtStats_PassiveData
---@param groups RuleGroup[]
function ApplyRuleGroupsToPassiveBoosts(passive_data, groups)
    -- add isn't supported on passives (yet?)
    ---@type string[]
    local pass_through = {}
    ---@type table<string, string>
    local unlock = {}
    ---@type string[]
    local seen_unlocks = {}
    ---@type string[]
    local seen_spells = {}

    for str in StringSplit(passive_data.Boosts, ";", true) do
        local unlocks_spell = str:match("UnlockSpell%(([^,%)]+)")
        if unlocks_spell then
            if unlock[unlocks_spell] == nil then
                unlock[unlocks_spell] = str
                table.insert(seen_unlocks, str)
                table.insert(seen_spells, unlocks_spell)
            end
        elseif str ~= "" then
            table.insert(pass_through, str)
        end
    end

    local spell_table = GetValidSpellTable(seen_spells)
    local filter_func = GetFilter(spell_table)

    for _, rg in ipairs(groups) do
        if filter_func(rg) then
            for _, rule in ipairs(rg.rules) do
                if rule.kind == "prefer" then
                    local seen_any = false
                    for _, spell in ipairs(rule.spells) do
                        if spell_table[spell] then
                            if not seen_any then
                                unlock[rule.spells[1]] = PlainReplace(unlock[spell], spell, rule.spells[1])
                                seen_any = true
                            end
                            spell_table[spell] = nil
                        end
                    end
                    if seen_any then spell_table[rule.spells[1]] = true end
                end
            end
        end
    end

    filter_func = GetFilter(spell_table)

    for _, rg in ipairs(groups) do
        if filter_func(rg) then
            for _, rule in ipairs(rg.rules) do
                if rule.kind == "remove" then
                    for _, spell in ipairs(rule.spells) do
                        spell_table[spell] = nil
                    end
                end
            end
        end
    end

    for spell, _ in pairs(spell_table) do
        if unlock[spell] then
            table.insert(pass_through, unlock[spell])
        end
    end

    passive_data.Boosts = table.concat(pass_through, ";")
end

---@param spell_list string[]
---@param groups RuleGroup[]
---@return string[]
local function ApplyRuleGroupsToLists(spell_list, groups)
    local spell_table = GetValidSpellTable(spell_list)

    --- rules are prioritized by type for predictable behavior
    local to_add = {}
    local filter_func = GetFilter(spell_table)
    for _, rg in pairs(groups) do
        if filter_func(rg) then
            for _, rule in ipairs(rg.rules) do
                if rule.kind == "add" then
                    for _, spell in pairs(rule.spells) do
                        to_add[spell] = true
                    end
                end
            end
        end
    end

    for spell, _ in pairs(to_add) do
        spell_table[spell] = true
    end

    filter_func = GetFilter(spell_table)
    for _, rg in ipairs(groups) do
        if filter_func(rg) then
            for _, rule in ipairs(rg.rules) do
                if rule.kind == "prefer" then
                    local seen_any = false
                    for _, spell in ipairs(rule.spells) do
                        if spell_table[spell] then
                            seen_any = true
                            spell_table[spell] = nil
                        end
                    end
                    if seen_any then spell_table[rule.spells[1]] = true end
                end
            end
        end
    end

    filter_func = GetFilter(spell_table)
    for _, rg in ipairs(groups) do
        if filter_func(rg) then
            for _, rule in pairs(rg.rules) do
                if rule.kind == "remove" then
                    for _, spell in pairs(rule.spells) do
                        spell_table[spell] = nil
                    end
                end
            end
        end
    end

    ---@type string[]
    local ret = {}
    for spell, _ in pairs(spell_table) do table.insert(ret, spell) end
    table.sort(ret, SpellSortFunc)
    return ret
end

---@return table<string,table<string, true>>, table<string,table<string, true>>
function GetListsAndPassives()
    ---@type table<string,table<string, true>>
    local spell_lists = {}
    ---@type table<string,table<string, true>>
    local passives = {}

    local prog_to_class = {}

    for class_uuid, desc in StaticDataIterator("ClassDescription") do
        prog_to_class[desc.ProgressionTableUUID] = class_uuid
        spell_lists[class_uuid] = {}
        passives[class_uuid] = {}
    end

    for _, pd in StaticDataIterator("Progression") do
        local class_uuid = prog_to_class[pd.TableUUID]
        if class_uuid then
            for _, this_select in ipairs(pd.AddSpells) do
                spell_lists[class_uuid][this_select.SpellUUID] = true
            end
            for _, this_select in ipairs(pd.SelectSpells) do
                spell_lists[class_uuid][this_select.SpellUUID] = true
            end

            local passives_added = pd.PassivesAdded or ""
            for passive in StringSplit(passives_added, ";", true) do
                passives[class_uuid][passive] = true
            end

            for _, this_select in ipairs(pd.SelectPassives) do
                local passive_list = GetExtPassiveList(this_select.UUID)
                if passive_list then
                    for _, passive in pairs(passive_list.Passives) do
                        passives[class_uuid][passive] = true
                    end
                end
            end
        end
    end

    return spell_lists, passives
end

---@class (exact) SCG
---@field class table<string, RuleGroup[]>
---@field passive table<string, RuleGroup[]>
---@field spell_list table<string, RuleGroup[]>

---@class (exact) WCG
---@field class RuleGroup[]
---@field passive RuleGroup[]
---@field spell_list RuleGroup[]

---@param rules RuleGroup[]
---@return SCG, WCG
local function grouped_by_scope_id(rules)
    ---@type SCG
    local grouped = { class = {}, passive = {}, spell_list = {} }
    ---@type WCG
    local wildcards = { class = {}, passive = {}, spell_list = {} }

    for _, rg in ipairs(rules) do
        for scope_name, _ in pairs(IsScope) do
            if rg.wildcards[scope_name] then
                table.insert(wildcards[scope_name], rg)
            else
                for uuid, _ in pairs(rg.scopes[scope_name]) do
                    local t = grouped[scope_name][uuid] or {}
                    table.insert(t, rg)
                    grouped[scope_name][uuid] = t
                end
            end
        end
    end

    return grouped, wildcards
end

function ModifyLists()
    local ok, config = pcall(LoadUserSettings)
    if not ok then
        Ext.Log.PrintError(config)
        return
    end

    local active_rules = GetActiveRules(config)
    --- We don't early exist with no active rules, as the framework
    --- also fixes some issues with prepared casters and missing spells
    --- included on spell lists in the proccess.
    local sc_groups, wildcards = grouped_by_scope_id(active_rules)
    local spell_lists_by_class, passives_by_class = GetListsAndPassives()

    local dump_lists_by_class = {}
    local dump_before_spell_lists = {}
    local dump_after_spell_lists = {}
    local dump_spells_mods = {}

    local dump_map = {
        ["/class_lists.json"] = dump_lists_by_class,
        ["/spell_lists_before.json"] = dump_before_spell_lists,
        ["/spell_lists_after.json"] = dump_after_spell_lists,
        ["/spell_mods.json"] = dump_spells_mods,
    }

    if config.dump_lists then
        for class_uuid, spell_lists in pairs(spell_lists_by_class) do
            dump_lists_by_class[class_uuid] = {}
            for sl_uuid, _ in pairs(spell_lists) do
                table.insert(dump_lists_by_class[class_uuid], sl_uuid)
            end
        end

        local mod_cache = {}

        for _, name in pairs(Ext.Stats.GetStats("SpellData")) do
            ---@type ExtStats_SpellData
            ---@diagnostic disable-next-line: assign-type-mismatch
            local stats = Ext.Stats.Get(name)
            if stats then

                local mod_name = mod_cache[stats.OriginalModId]
                if mod_name == nil then
                    local modobj = Ext.Mod.GetMod(stats.OriginalModId)
                    mod_name = modobj and modobj.Info.Name or "???"
                    mod_cache[stats.OriginalModId] = mod_name
                end

                dump_spells_mods[name] = {
                    ["Level"] = stats.Level,
                    ["OriginalModId"] = stats.OriginalModId,
                    ["OriginalModName"] = mod_name,
                    ["DisplayName"] = Ext.Loca.GetTranslatedString(stats.DisplayName) or ""
                }

            end
        end
    end

    --- avoid modifying repeating alterations
    --- use class data to augment spell list and passive rules

    for _, rg in ipairs(wildcards.class) do
        for _, spell_lists in ipairs(spell_lists_by_class) do
            for sl_uuid, _ in pairs(spell_lists) do
                local groups = sc_groups.spell_list[sl_uuid] or {}
                table.insert(groups, rg)
                sc_groups.spell_list[sl_uuid] = groups
            end
        end

        for _, passives in ipairs(passives_by_class) do
            for passive, _ in pairs(passives) do
                local groups = sc_groups.passive[passive] or {}
                table.insert(groups, rg)
                sc_groups.passive[passive] = groups
            end
        end
    end

    for uuid, rules in pairs(sc_groups.class) do
        local spell_lists = spell_lists_by_class[uuid]
        if spell_lists then
            for sl_uuid, _ in pairs(spell_lists) do
                local groups = sc_groups.spell_list[sl_uuid] or {}
                for _, rg in ipairs(rules) do table.insert(groups, rg) end
                sc_groups.spell_list[sl_uuid] = groups
            end
        end

        local passives = passives_by_class[uuid]
        if passives then
            for passive, _ in pairs(passives) do
                local groups = sc_groups.passive[passive] or {}
                for _, rg in ipairs(rules) do table.insert(groups, rg) end
                sc_groups.passive[passive] = groups
            end
        end
    end

    for uuid, sl in StaticDataIterator("SpellList") do
        local groups = sc_groups.spell_list[uuid] or {}
        for _, rg in pairs(wildcards.spell_list) do
            table.insert(groups, rg)
        end

        if config.dump_lists then
            dump_before_spell_lists[uuid] = {}
            for _, spell_name in pairs(sl.Spells) do
                table.insert(dump_before_spell_lists[uuid], spell_name)
            end
        end

        sl.Spells = ApplyRuleGroupsToLists(sl.Spells, groups)

        if config.dump_lists then
            dump_after_spell_lists[uuid] = {}
            for _, spell_name in pairs(sl.Spells) do
                table.insert(dump_after_spell_lists[uuid], spell_name)
            end
        end

    end

    for _, name in pairs(Ext.Stats.GetStats("PassiveData")) do
        ---@type ExtStats_PassiveData?
        ---@diagnostic disable-next-line: assign-type-mismatch
        local stats = Ext.Stats.Get(name)
        if stats then
            local groups = sc_groups.passive[name] or {}
            for _, rg in pairs(wildcards.passive) do
                table.insert(groups, rg)
            end

            if #groups > 0 then
                ApplyRuleGroupsToPassiveBoosts(stats, groups)
            end
        end

    end

    if config.dump_lists then
        local mod_dir = Ext.Mod.GetMod("c78d58b7-2bc5-4a13-975c-cd7cf9a42630").Info.Directory
        for filename_fragment, data in pairs(dump_map) do
            local filename = mod_dir .. filename_fragment
            Ext.IO.SaveFile(filename, Ext.Json.Stringify(data))
        end
    end

end
