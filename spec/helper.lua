-------------------------------------------------------------------------------
-- spec/helper.lua
-- Shared busted fixture for DragonToast specs.
--
-- Points package.path at the shared WoW test harness (wow-workflows/testing),
-- installs its WoW API mock and secret-value wrappers, then adds the WoW API
-- that DragonToast needs and the harness does not provide.
--
-- Require this module at the top of every spec, before any addon file loads:
-- the secret wrappers replace ipairs/pairs/next/... and must be in place
-- before addon code caches those globals.
--
-- The returned table falls back to the shared mock, so specs use
-- mock.SetTime, mock.SetInCombat, ... next to the DragonToast helpers.
-------------------------------------------------------------------------------

local testingRoot = os.getenv("WOW_TESTING") or "../wow-workflows/testing"
package.path = testingRoot .. "/?.lua;" .. package.path

local wow = require("wow_mock")
wow.install()

local M = setmetatable({}, { __index = wow })

local function noop() end

-------------------------------------------------------------------------------
-- DragonToast state controlled by specs
-------------------------------------------------------------------------------

local function ResetState()
    M._money = 0          -- GetMoney()
    M._factionRows = {}   -- GetNumFactions() / GetFactionInfo(index)
    M._suppressed = false -- ns.MessageBridge.IsSuppressed()
end

ResetState()

-------------------------------------------------------------------------------
-- WoW API the shared harness does not provide
-------------------------------------------------------------------------------

-- The ToastManager anchor frame also calls these frame methods.
local region = { SetAllPoints = noop, SetColorTexture = noop, SetPoint = noop, SetText = noop }
local function CreateRegion() return region end

local sharedCreateFrame = CreateFrame
function CreateFrame(...)
    local frame = sharedCreateFrame(...)
    frame.SetMovable = noop
    frame.SetClampedToScreen = noop
    frame.SetFrameStrata = noop
    frame.EnableMouse = noop
    frame.CreateTexture = CreateRegion
    frame.CreateFontString = CreateRegion
    return frame
end

UIParent = CreateFrame("Frame")

PlaySoundFile = noop

C_CurrencyInfo = {
    GetCoinTextureString = function(copper)
        return tostring(copper) .. "c"
    end,
}

function GetMoney()
    return M._money
end

function GetNumFactions()
    return #M._factionRows
end

function GetFactionInfo(index)
    local row = M._factionRows[index]
    if not row then return nil end
    return row.name, nil, nil, nil, nil, row.barValue, nil, nil, row.isHeader,
        nil, nil, nil, nil, row.factionID
end

-- Every library resolves to a LibSharedMedia stand-in without media.
function LibStub()
    return { Fetch = noop }
end

-------------------------------------------------------------------------------
-- Namespace builder
-------------------------------------------------------------------------------

function M.CreateNamespace()
    local ns = {}

    -- Color constants
    ns.COLOR_GOLD = "|cffffd700"
    ns.COLOR_GREEN = "|cff00ff00"
    ns.COLOR_RED = "|cffff0000"
    ns.COLOR_GRAY = "|cff888888"
    ns.COLOR_WHITE = "|cffffffff"
    ns.COLOR_RESET = "|r"

    -- Utility functions
    ns.Print = noop
    ns.DebugPrint = noop
    function ns.FormatNumber(num)
        if num >= 1000000 then
            return string.format("%.1fM", num / 1000000)
        elseif num >= 1000 then
            return string.format("%.1fK", num / 1000)
        end
        return tostring(num)
    end

    -- Initialize sub-tables
    ns.QueueUtils = {}
    ns.ToastManager = {}
    ns.TestToasts = {}

    -- Mock ToastFrame
    ns.ToastFrame = {
        Acquire = function()
            return CreateFrame("Button")
        end,
        Populate = function(frame, lootData)
            frame.lootData = lootData
        end,
        Release = function(frame)
            frame.lootData = nil
        end,
    }

    -- Mock ToastAnimations
    ns.ToastAnimations = {
        PlayLifecycle = noop,
        UpdateLifecycle = noop,
        SetPosition = function(frame, point, relativeTo, relativePoint, x, y)
            frame:SetPoint(point, relativeTo, relativePoint, x, y)
            frame._anchorY, frame._targetY = y, y
        end,
        GetLayoutY = function(frame) return frame._anchorY end,
        PlaySlide = function(frame, _, y, point, relativeTo, relativePoint, x)
            frame:SetPoint(point, relativeTo, relativePoint, x, y)
            frame._anchorY, frame._targetY = y, y
            return 0
        end,
        StopSlide = noop,
        GetSlideRemaining = function() return 0 end,
        StopAll = noop,
        Dismiss = noop,
    }

    -- Mock MessageBridge
    ns.MessageBridge = {
        IsSuppressed = function() return M._suppressed end,
    }

    -- Mock HonorListener
    ns.HonorListener = {
        GetHonorIcon = function() return 463450 end,
    }

    ns.ReputationListener = {
        GetReputationIcon = function(direction)
            return direction == "loss" and "ReputationLoss" or "ReputationGain"
        end,
    }

    -- Mock Addon (Ace3 mixin)
    ns.Addon = {
        db = {
            profile = {
                enabled = true,
                display = {
                    maxToasts = 5,
                    toastWidth = 300,
                    toastHeight = 40,
                    growDirection = "UP",
                    anchorPoint = "RIGHT",
                    anchorX = -20,
                    anchorY = 0,
                    spacing = 8,
                    showQuantity = true,
                },
                filters = {
                    minQuality = 0,
                    showSelfLoot = true,
                    showGroupLoot = true,
                    showCurrency = true,
                    showGold = true,
                    showMoneyLoss = true,
                    showQuestItems = true,
                    showXP = true,
                    showHonor = true,
                    showMail = true,
                    showReputation = true,
                    showReputationLoss = true,
                },
                combat = {
                    deferInCombat = false,
                },
                sound = {
                    enabled = false,
                    soundFile = "None",
                },
                animation = {
                    enableAnimations = true,
                    holdDuration = 4,
                },
                appearance = {
                    iconSize = 32,
                },
                elvui = {
                    useSkin = false,
                },
                minimap = {
                    hide = false,
                },
            },
        },
        ScheduleRepeatingTimer = function() return {} end,
        ScheduleTimer = function(_, func, _)
            -- In tests, execute immediately (no real timer)
            if func then func() end
            return {}
        end,
        CancelTimer = noop,
        RegisterEvent = noop,
        UnregisterEvent = noop,
    }

    -- Mock AceLocale (identity passthrough: L["key"] returns "key")
    -- Format-string keys need explicit values so string.format() works in tests.
    ns.L = setmetatable({
        FORMAT_PLUS_XP = "+%s XP",
        FORMAT_PLUS_HONOR = "+%s Honor",
        FORMAT_PLUS_REPUTATION = "+%s Reputation",
        FORMAT_MINUS_REPUTATION = "-%s Reputation",
        FORMAT_ILVL = "ilvl %s",
        FORMAT_MAIL_FROM = "Mail - %s",
        CONFIRM_DELETE_PROFILE = "Are you sure you want to delete the profile \"%s\"?",
    }, {
        __index = function(_, key)
            return key
        end,
    })

    return ns
end

-------------------------------------------------------------------------------
-- Module loader
-------------------------------------------------------------------------------

-- Load ToastManager and its QueueUtils dependency as the client does:
-- chunk(ADDON_NAME, ns).
function M.LoadToastManager(ns)
    assert(loadfile("DragonToast/Core/QueueUtils.lua"))("DragonToast", ns)
    assert(loadfile("DragonToast/Display/ToastManager.lua"))("DragonToast", ns)
    return ns.ToastManager
end

-------------------------------------------------------------------------------
-- Reset helpers
-------------------------------------------------------------------------------

-- Reset the shared mock (clock, combat, frames, ...), the DragonToast state
-- and the toasts held by ns.ToastManager.
function M.Reset(ns)
    wow.reset()
    ResetState()

    local t = ns.ToastManager._test
    if t then
        wipe(t.activeToasts)
        t.QueueReset(t.toastQueue)
        t.QueueReset(t.combatQueue)
    end
end

return M
