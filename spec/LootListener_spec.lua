-------------------------------------------------------------------------------
-- LootListener_spec.lua
-- Unit tests for shared loot parsing and client adapters
-------------------------------------------------------------------------------

local mock = require("spec.helper")
local S = require("secrets")

local ITEM_LINK = "|cffffffff|Hitem:12345::::::::|h[Amani Training Dummy]|h|r"
local ITEM_NAME = "Amani Training Dummy"

local LOOT_GLOBALS = {
    "C_Item", "GetItemInfo", "GOLD_AMOUNT", "SILVER_AMOUNT", "COPPER_AMOUNT",
    "GOLD_AMOUNT_TEXTURE", "SILVER_AMOUNT_TEXTURE", "COPPER_AMOUNT_TEXTURE", "UNKNOWN", "geterrorhandler",
    "WOW_PROJECT_ID", "WOW_PROJECT_MAINLINE", "WOW_PROJECT_CLASSIC", "WOW_PROJECT_CAMELOT",
    "WOW_PROJECT_BURNING_CRUSADE_CLASSIC", "WOW_PROJECT_MISTS_CLASSIC",
}

local function SetLootGlobals()
    local savedGlobals = {}
    for _, name in ipairs(LOOT_GLOBALS) do
        savedGlobals[name] = rawget(_G, name)
    end

    rawset(_G, "GOLD_AMOUNT", "%dg")
    rawset(_G, "SILVER_AMOUNT", "%ds")
    rawset(_G, "COPPER_AMOUNT", "%dc")
    rawset(_G, "GOLD_AMOUNT_TEXTURE", "%d|Tgold|t")
    rawset(_G, "SILVER_AMOUNT_TEXTURE", "%d|Tsilver|t")
    rawset(_G, "COPPER_AMOUNT_TEXTURE", "%d|Tcopper|t")
    rawset(_G, "UNKNOWN", "Unknown")
    rawset(_G, "GetItemInfo", nil)
    rawset(_G, "C_Item", {
        GetItemInfo = function(itemLink)
            local itemName = itemLink and itemLink:match("%[(.-)%]")
            if not itemName then return nil end

            return itemName, itemLink, 1, 1, 1, "Miscellaneous", "Junk", 1, "", 134400
        end,
    })
    rawset(_G, "geterrorhandler", function()
        return function(message) error(message, 0) end
    end)

    return savedGlobals
end

local function RestoreLootGlobals(savedGlobals)
    for _, name in ipairs(LOOT_GLOBALS) do
        rawset(_G, name, savedGlobals[name])
    end
end

local function LoadListenerUtils(ns)
    local chunk, err = loadfile("DragonToast/Core/ListenerUtils.lua")
    if not chunk then
        error("Failed to load DragonToast/Core/ListenerUtils.lua: " .. (err or "unknown error"))
    end

    chunk("DragonToast", ns)
end

local function LoadLootListenerShared(ns)
    local chunk, err = loadfile("DragonToast/Listeners/LootListener_Shared.lua")
    if not chunk then
        error("Failed to load DragonToast/Listeners/LootListener_Shared.lua: " .. (err or "unknown error"))
    end

    chunk("DragonToast", ns)
end

local function LoadLootListenerAdapter(ns, version)
    local path = "DragonToast/Listeners/LootListener_" .. version .. ".lua"
    local chunk, err = loadfile(path)
    if not chunk then
        error("Failed to load " .. path .. ": " .. (err or "unknown error"))
    end

    chunk("DragonToast", ns)
end

local function CreateAddon(eventHandlers)
    return {
        db = {
            profile = {
                enabled = true,
                filters = {
                    minQuality = 0,
                    showSelfLoot = true,
                    showGroupLoot = true,
                    showGold = true,
                    showMoneyLoss = true,
                    showQuestItems = true,
                },
            },
        },
        RegisterEvent = function(_, eventName, handler)
            eventHandlers[eventName] = handler
        end,
        UnregisterEvent = function(_, eventName)
            eventHandlers[eventName] = nil
        end,
        ScheduleTimer = function(_, callback)
            callback()
        end,
    }
end

local function CreateLootListenerHarness(lootCategories, adapterNames)
    local ns = mock.CreateNamespace()
    local queuedToasts = {}
    local eventHandlers = {}

    ns.ListenerUtils = {}
    ns.LootListenerShared = {}
    ns.ToastManager.QueueToast = function(lootData)
        queuedToasts[#queuedToasts + 1] = lootData
    end

    LoadListenerUtils(ns)
    LoadLootListenerShared(ns)

    local listener
    if adapterNames then
        for _, version in ipairs(adapterNames) do
            LoadLootListenerAdapter(ns, version)
        end
        listener = ns.LootListener
    else
        listener = ns.LootListenerShared.Create({
            versionName = "Spec",
            lootCategories = lootCategories,
        })
    end
    local addon = CreateAddon(eventHandlers)
    listener.Initialize(addon)

    return {
        queuedToasts = queuedToasts,
        chatLoot = eventHandlers.CHAT_MSG_LOOT,
        eventHandlers = eventHandlers,
        addon = addon,
        listener = listener,
    }
end

local function CreateDefaultHarness()
    return CreateLootListenerHarness({
        {
            name = "loot",
            self = {
                single = { fallbackString = "You receive loot: %s" },
                multi = { fallbackString = "You receive loot: %s x%d" },
            },
            other = {
                single = { fallbackString = "%s receives loot: %s." },
                multi = { fallbackString = "%s receives loot: %s x%d." },
            },
        },
    })
end

local function CreateCleanerLootMessagesHarness()
    return CreateLootListenerHarness({
        {
            name = "loot",
            self = {
                single = { globalString = "+ %s", fallbackString = "You receive loot: %s" },
                multi = { globalString = "+ %s x%d", fallbackString = "You receive loot: %s x%d" },
            },
            other = {
                single = { globalString = "+ %s : %s", fallbackString = "%s receives loot: %s." },
                multi = { globalString = "+ %s : %s x%d", fallbackString = "%s receives loot: %s x%d." },
            },
        },
    })
end

local function DispatchLoot(harness, message)
    harness.chatLoot(nil, message)
    assert.equal(1, #harness.queuedToasts)
    return harness.queuedToasts[1]
end

describe("LootListenerShared loot parsing", function()
    local savedGlobals

    before_each(function()
        savedGlobals = SetLootGlobals()
        mock.SetTime(100)
    end)

    after_each(function()
        RestoreLootGlobals(savedGlobals)
    end)

    it("parses CleanerLootMessages other-player loot without self attribution", function()
        local harness = CreateCleanerLootMessagesHarness()
        local lootData = DispatchLoot(harness, "+ Orwyn : " .. ITEM_LINK)

        assert.equal("Orwyn", lootData.looter)
        assert.is_false(lootData.isSelf)
        assert.equal(ITEM_LINK, lootData.itemLink)
        assert.equal(ITEM_NAME, lootData.itemName)
        assert.equal(1, lootData.quantity)
    end)

    it("parses CleanerLootMessages self loot as the local player", function()
        local harness = CreateCleanerLootMessagesHarness()
        local lootData = DispatchLoot(harness, "+ " .. ITEM_LINK)

        assert.equal("TestPlayer", lootData.looter)
        assert.is_true(lootData.isSelf)
        assert.equal(ITEM_LINK, lootData.itemLink)
        assert.equal(ITEM_NAME, lootData.itemName)
        assert.equal(1, lootData.quantity)
    end)

    it("parses CleanerLootMessages other-player loot quantities", function()
        local harness = CreateCleanerLootMessagesHarness()
        local lootData = DispatchLoot(harness, "+ Orwyn : " .. ITEM_LINK .. " x3")

        assert.equal("Orwyn", lootData.looter)
        assert.is_false(lootData.isSelf)
        assert.equal(3, lootData.quantity)
    end)

    it("parses CleanerLootMessages self loot quantities", function()
        local harness = CreateCleanerLootMessagesHarness()
        local lootData = DispatchLoot(harness, "+ " .. ITEM_LINK .. " x2")

        assert.equal("TestPlayer", lootData.looter)
        assert.is_true(lootData.isSelf)
        assert.equal(2, lootData.quantity)
    end)

    it("parses Blizzard other-player loot", function()
        local harness = CreateDefaultHarness()
        local lootData = DispatchLoot(harness, "Orwyn receives loot: " .. ITEM_LINK .. ".")

        assert.equal("Orwyn", lootData.looter)
        assert.is_false(lootData.isSelf)
        assert.equal(ITEM_LINK, lootData.itemLink)
        assert.equal(ITEM_NAME, lootData.itemName)
        assert.equal(1, lootData.quantity)
    end)

    it("parses Blizzard self loot", function()
        local harness = CreateDefaultHarness()
        local lootData = DispatchLoot(harness, "You receive loot: " .. ITEM_LINK)

        assert.equal("TestPlayer", lootData.looter)
        assert.is_true(lootData.isSelf)
        assert.equal(ITEM_LINK, lootData.itemLink)
        assert.equal(ITEM_NAME, lootData.itemName)
        assert.equal(1, lootData.quantity)
    end)

    it("reports a secret loot message that passes the string type check", function()
        -- Retail secret strings report type "string", so only the pcall around
        -- the parser keeps the event dispatcher alive.
        local reported = {}
        rawset(_G, "geterrorhandler", function()
            return function(message) reported[#reported + 1] = message end
        end)
        local harness = CreateDefaultHarness()

        harness.chatLoot(nil, S.new("You receive loot: " .. ITEM_LINK))

        assert.equal(0, #harness.queuedToasts)
        assert.equal(1, #reported)
        assert.matches("ParseLootMessage failed", reported[1], 1, true)
        assert.matches("secret", reported[1], 1, true)
    end)
end)

describe("LootListener client adapters", function()
    local savedGlobals

    before_each(function()
        savedGlobals = SetLootGlobals()
        mock.SetTime(100)
        rawset(_G, "WOW_PROJECT_MAINLINE", 1)
        rawset(_G, "WOW_PROJECT_CLASSIC", 2)
        rawset(_G, "WOW_PROJECT_CAMELOT", 18)
        rawset(_G, "WOW_PROJECT_BURNING_CRUSADE_CLASSIC", 5)
        rawset(_G, "WOW_PROJECT_MISTS_CLASSIC", 19)
    end)

    after_each(function()
        RestoreLootGlobals(savedGlobals)
    end)

    it("emits item notifications on WoW: Forever project 18", function()
        rawset(_G, "WOW_PROJECT_ID", 18)
        local harness = CreateLootListenerHarness(nil, { "Retail" })
        local lootData = DispatchLoot(harness, "You receive loot: " .. ITEM_LINK .. "x2")

        assert.equal(12345, lootData.itemID)
        assert.equal(ITEM_LINK, lootData.itemLink)
        assert.equal(ITEM_NAME, lootData.itemName)
        assert.equal(2, lootData.quantity)
        assert.equal("TestPlayer", lootData.looter)
        assert.is_true(lootData.isSelf)
    end)

    it("emits Retail item notifications without a Camelot constant", function()
        rawset(_G, "WOW_PROJECT_ID", 1)
        rawset(_G, "WOW_PROJECT_CAMELOT", nil)
        local harness = CreateLootListenerHarness(nil, { "Retail" })
        local lootData = DispatchLoot(harness, "Orwyn receives loot: " .. ITEM_LINK .. ".")

        assert.equal(ITEM_LINK, lootData.itemLink)
        assert.equal(ITEM_NAME, lootData.itemName)
        assert.equal("Orwyn", lootData.looter)
        assert.is_false(lootData.isSelf)
    end)

    it("preserves TBC loot parsing when the Retail adapter loads afterward", function()
        rawset(_G, "WOW_PROJECT_ID", 5)
        rawset(_G, "WOW_PROJECT_CAMELOT", nil)
        local harness = CreateLootListenerHarness(nil, { "TBC", "Retail" })
        local lootData = DispatchLoot(harness, "You receive loot: " .. ITEM_LINK .. "x2.")

        assert.equal(ITEM_LINK, lootData.itemLink)
        assert.equal(2, lootData.quantity)
        assert.is_true(lootData.isSelf)
    end)

    it("emits item notifications on Classic Era project 2 via the TBC adapter", function()
        rawset(_G, "WOW_PROJECT_ID", 2)
        rawset(_G, "WOW_PROJECT_CAMELOT", nil)
        local harness = CreateLootListenerHarness(nil, { "TBC", "Mists", "Retail" })
        local lootData = DispatchLoot(harness, "You receive loot: " .. ITEM_LINK .. "x2.")

        assert.equal(ITEM_LINK, lootData.itemLink)
        assert.equal(2, lootData.quantity)
        assert.is_true(lootData.isSelf)
    end)

    it("preserves Mists loot parsing when the Retail adapter loads afterward", function()
        rawset(_G, "WOW_PROJECT_ID", 19)
        local harness = CreateLootListenerHarness(nil, { "Mists", "Retail" })
        local lootData = DispatchLoot(harness, "You receive loot: " .. ITEM_LINK .. "x2.")

        assert.equal(ITEM_LINK, lootData.itemLink)
        assert.equal(2, lootData.quantity)
        assert.is_true(lootData.isSelf)
    end)
end)

describe("LootListenerShared money loss detection", function()
    local savedGlobals

    before_each(function()
        savedGlobals = SetLootGlobals()
        mock._money = 0
        mock.SetTime(100)
    end)

    after_each(function()
        RestoreLootGlobals(savedGlobals)
    end)

    it("registers and unregisters money lifecycle events", function()
        local harness = CreateDefaultHarness()

        assert.is_function(harness.eventHandlers.PLAYER_ENTERING_WORLD)
        assert.is_function(harness.eventHandlers.PLAYER_MONEY)

        harness.listener.Shutdown()

        assert.is_nil(harness.eventHandlers.PLAYER_ENTERING_WORLD)
        assert.is_nil(harness.eventHandlers.PLAYER_MONEY)
    end)

    it("baselines on entering world and queues each later loss", function()
        local harness = CreateDefaultHarness()
        mock._money = 10000
        harness.eventHandlers.PLAYER_ENTERING_WORLD()
        assert.equal(0, #harness.queuedToasts)

        mock._money = 7500
        harness.eventHandlers.PLAYER_MONEY()
        mock._money = 7000
        harness.eventHandlers.PLAYER_MONEY()

        assert.equal(2, #harness.queuedToasts)
        assert.equal(2500, harness.queuedToasts[1].copperAmount)
        assert.equal(500, harness.queuedToasts[2].copperAmount)
        assert.equal("loss", harness.queuedToasts[1].moneyDirection)
    end)

    it("does not toast first samples or non-negative deltas", function()
        local harness = CreateDefaultHarness()
        mock._money = 10000
        harness.eventHandlers.PLAYER_MONEY()
        harness.eventHandlers.PLAYER_MONEY()
        mock._money = 11000
        harness.eventHandlers.PLAYER_MONEY()

        assert.equal(0, #harness.queuedToasts)
    end)

    it("updates the baseline while disabled and while the loss filter is off", function()
        local harness = CreateDefaultHarness()
        mock._money = 10000
        harness.eventHandlers.PLAYER_ENTERING_WORLD()

        harness.addon.db.profile.enabled = false
        mock._money = 9000
        harness.eventHandlers.PLAYER_MONEY()
        harness.addon.db.profile.enabled = true
        harness.addon.db.profile.filters.showMoneyLoss = false
        mock._money = 8000
        harness.eventHandlers.PLAYER_MONEY()
        harness.addon.db.profile.filters.showMoneyLoss = true
        mock._money = 7500
        harness.eventHandlers.PLAYER_MONEY()

        assert.equal(1, #harness.queuedToasts)
        assert.equal(500, harness.queuedToasts[1].copperAmount)
    end)
end)
