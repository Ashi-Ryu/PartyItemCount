-- PartyItemCount.lua
-- Very small party-comm tooltip helper for Ascension/UI 30300
local ADDON = "PartyItemCount"
local PREFIX = "PIC" -- addon comm prefix
local CACHE_TTL = 10 -- seconds to keep cache for an itemID
local REQUEST_TIMEOUT = 3 -- how long to wait for replies before stopping
local cache = {} -- cache[itemID] = { ts = time(), results = { [playerName]=count, ... } }
local pending = {} -- pending[itemID] = { ts = time() }
local isRefreshing = false

-- register comm prefix if API requires it
if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
    C_ChatInfo.RegisterAddonMessagePrefix(PREFIX) -- register to receive messages for this prefix.
end

-- Helper: parse itemID from itemLink
local function GetItemIDFromLink(link)
    if not link then return nil end
    local itemID = link:match("item:(%d+)")
    return itemID and tonumber(itemID)
end

-- Helper: add cached result
local function AddCache(itemID, player, count)
    cache[itemID] = cache[itemID] or { ts = time(), results = {} }
    cache[itemID].ts = time()
    cache[itemID].results[player] = count
end

-- Helper: get cached results if still fresh
local function GetCached(itemID)
    local entry = cache[itemID]
    if not entry then return nil end
    if time() - entry.ts > CACHE_TTL then
        cache[itemID] = nil
        return nil
    end
    return entry.results
end

-- Send a request to party for a given itemID
local function SendRequest(itemID)
    -- don't spam multiple requests in parallel for same item
    if pending[itemID] and (time() - pending[itemID].ts) < REQUEST_TIMEOUT then
        return
    end
    cache[itemID] = { ts = time(), results = {} }
    pending[itemID] = { ts = time() }
    -- add self count immediately
    local myName = UnitName("player")
    local myCount = GetItemCount(itemID) or 0
    AddCache(itemID, myName, myCount)
    local payload = "REQ:" .. tostring(itemID)
    -- Party-level only (keeps comm local to party). Use C_ChatInfo to send addon messages.
    if C_ChatInfo and C_ChatInfo.SendAddonMessage then
        C_ChatInfo.SendAddonMessage(PREFIX, payload, "PARTY")
    else
        -- fallback to legacy SendAddonMessage if present
        if SendAddonMessage then
            SendAddonMessage(PREFIX, payload, "PARTY")
        end
    end
end

-- Send a response (this client replies with its count)
local function SendResponse(target, itemID, count)
    -- Response format: RSP:<itemID>:<count>
    local payload = ("RSP:%d:%d"):format(itemID, count or 0)
    if C_ChatInfo and C_ChatInfo.SendAddonMessage then
        -- if 'target' is nil, send to PARTY (everyone in party)
        if target then
            C_ChatInfo.SendAddonMessage(PREFIX, payload, "WHISPER", target)
        else
            C_ChatInfo.SendAddonMessage(PREFIX, payload, "PARTY")
        end
    else
        if target and SendAddonMessage then
            SendAddonMessage(PREFIX, payload, "WHISPER", target)
        elseif SendAddonMessage then
            SendAddonMessage(PREFIX, payload, "PARTY")
        end
    end
end

-- Update the tooltip if it's currently showing the specified item
local function UpdateTooltipForItem(itemID)
    local name, link = GameTooltip:GetItem()
    if not link then return end
    local tipItemID = GetItemIDFromLink(link)
    if tipItemID ~= itemID then return end

    isRefreshing = true
    GameTooltip:ClearLines()
    GameTooltip:SetHyperlink(link)

    local results = GetCached(itemID) or {}
    local hasResults = next(results) ~= nil

    if hasResults or pending[itemID] or true then  -- always add a section for consistency
        GameTooltip:AddLine(" ")
        if hasResults then
            GameTooltip:AddLine("Party item counts:")
            for playerName, cnt in pairs(results) do
                GameTooltip:AddLine((" %s: %d"):format(playerName, cnt))
            end
            if pending[itemID] then
                GameTooltip:AddLine("(updating...)")
            end
        elseif pending[itemID] then
            GameTooltip:AddLine("Requesting party counts...")
        else
            GameTooltip:AddLine("Party item counts: (no responses)")
        end
    end

    GameTooltip:Show()
    isRefreshing = false
end

-- Handler for incoming addon messages (requests/responses)
local f = CreateFrame("Frame")
f:RegisterEvent("CHAT_MSG_ADDON")
f:SetScript("OnEvent", function(self, event, prefix, message, channel, sender, ...)
    if prefix ~= PREFIX then return end
    if not message then return end
    -- message formats:
    -- REQ:<itemID> -> someone asks for counts of itemID
    -- RSP:<itemID>:<count> -> reply with count
    local cmd, rest = message:match("^(%u+):?(.*)$")
    if cmd == "REQ" and rest and tonumber(rest) then
        local itemID = tonumber(rest)
        -- reply with our count
        local myCount = GetItemCount(itemID) or 0 -- global function to get counts in this client
        -- send response back to party (we could whisper the sender but keep simple and send PARTY)
        SendResponse(nil, itemID, myCount)
        return
    elseif cmd == "RSP" then
        local itemID, count = rest:match("^(%d+):(%d+)")
        itemID = itemID and tonumber(itemID)
        count = count and tonumber(count)
        if itemID and count then
            -- add to cache under sender
            AddCache(itemID, sender, count)
            -- update tooltip if pending
            if pending[itemID] then
                UpdateTooltipForItem(itemID)
            end
        end
    end
end)

-- Hook the item tooltip
GameTooltip:HookScript("OnTooltipSetItem", function(self)
    if isRefreshing then return end

    local name, link = self:GetItem()
    if not link then return end
    local itemID = GetItemIDFromLink(link)
    if not itemID then return end

    -- check if we have fresh cache; if not, request
    if not GetCached(itemID) then
        SendRequest(itemID)
        C_Timer.After(REQUEST_TIMEOUT, function()
            pending[itemID] = nil
            UpdateTooltipForItem(itemID)
        end)
    end

    -- update the tooltip now (with cache or pending status)
    UpdateTooltipForItem(itemID)
end)