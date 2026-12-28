-- ============================================================================
-- TenancyEvents.lua
-- Multiplayer: clients ask, the server decides and tells everyone.
--
--   NXTenancyActionEvent     client -> server   a player's request
--   NXTenancySyncEvent       server -> clients  full tenancy state
--   NXTenancyOwnershipEvent  server -> clients  farmland changed hands
--   NXTenancyNotifyEvent     server -> clients  message for one farm
-- ============================================================================

-- ---------------------------------------------------------------------------
NXTenancyActionEvent = {}
local NXTenancyActionEvent_mt = Class(NXTenancyActionEvent, Event)
InitEventClass(NXTenancyActionEvent, "NXTenancyActionEvent")

function NXTenancyActionEvent.emptyNew()
    return Event.new(NXTenancyActionEvent_mt)
end

function NXTenancyActionEvent.new(action, farmId, a1, a2)
    local self = NXTenancyActionEvent.emptyNew()
    self.action, self.farmId, self.a1, self.a2 = action, farmId, a1, a2
    return self
end

function NXTenancyActionEvent:writeStream(streamId, connection)
    streamWriteUInt8(streamId, self.action)
    streamWriteInt32(streamId, self.farmId or 0)
    streamWriteInt32(streamId, self.a1 or 0)
    streamWriteInt32(streamId, self.a2 or 0)
end

function NXTenancyActionEvent:readStream(streamId, connection)
    self.action = streamReadUInt8(streamId)
    self.farmId = streamReadInt32(streamId)
    self.a1     = streamReadInt32(streamId)
    self.a2     = streamReadInt32(streamId)
    self:run(connection)
end

function NXTenancyActionEvent:run(connection)
    if connection:getIsServer() then return end   -- only the server acts on requests
    if g_nxTenancy ~= nil then
        g_nxTenancy:executeAction(self.action, self.farmId, self.a1, self.a2, connection)
    end
end

-- ---------------------------------------------------------------------------
NXTenancySyncEvent = {}
local NXTenancySyncEvent_mt = Class(NXTenancySyncEvent, Event)
InitEventClass(NXTenancySyncEvent, "NXTenancySyncEvent")

function NXTenancySyncEvent.emptyNew()
    return Event.new(NXTenancySyncEvent_mt)
end

function NXTenancySyncEvent.new()
    return NXTenancySyncEvent.emptyNew()
end

function NXTenancySyncEvent:writeStream(streamId, connection)
    g_nxTenancy:writeState(streamId)
end

function NXTenancySyncEvent:readStream(streamId, connection)
    if g_server ~= nil or g_nxTenancy == nil then
        -- the host already holds the truth; consume the stream and ignore it
        local scratch = setmetatable({ settings = {}, settingListeners = {}, changeListeners = {} },
            { __index = NXTenancyManager })
        scratch:readState(streamId)
        return
    end
    g_nxTenancy:readState(streamId)
end

-- ---------------------------------------------------------------------------
NXTenancyOwnershipEvent = {}
local NXTenancyOwnershipEvent_mt = Class(NXTenancyOwnershipEvent, Event)
InitEventClass(NXTenancyOwnershipEvent, "NXTenancyOwnershipEvent")

function NXTenancyOwnershipEvent.emptyNew()
    return Event.new(NXTenancyOwnershipEvent_mt)
end

function NXTenancyOwnershipEvent.new(farmlandId, farmId)
    local self = NXTenancyOwnershipEvent.emptyNew()
    self.farmlandId, self.farmId = farmlandId, farmId
    return self
end

function NXTenancyOwnershipEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmlandId)
    streamWriteInt32(streamId, self.farmId)
end

function NXTenancyOwnershipEvent:readStream(streamId, connection)
    self.farmlandId = streamReadInt32(streamId)
    self.farmId     = streamReadInt32(streamId)
    if g_server == nil and g_farmlandManager ~= nil then
        NXTenancyUtil.setOwnership(self.farmlandId, self.farmId)
    end
end

-- ---------------------------------------------------------------------------
NXTenancyNotifyEvent = {}
local NXTenancyNotifyEvent_mt = Class(NXTenancyNotifyEvent, Event)
InitEventClass(NXTenancyNotifyEvent, "NXTenancyNotifyEvent")

function NXTenancyNotifyEvent.emptyNew()
    return Event.new(NXTenancyNotifyEvent_mt)
end

function NXTenancyNotifyEvent.new(farmId, text, kind)
    local self = NXTenancyNotifyEvent.emptyNew()
    self.farmId, self.text, self.kind = farmId, text, kind
    return self
end

function NXTenancyNotifyEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteString(streamId, self.text or "")
    streamWriteString(streamId, self.kind or "INFO")
end

function NXTenancyNotifyEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.text   = streamReadString(streamId)
    self.kind   = streamReadString(streamId)
    if g_server == nil and NXTenancyUtil.playerFarmId() == self.farmId then
        NXTenancyUtil.notify(self.text, self.kind)
    end
end

-- ---------------------------------------------------------------------------
-- Send the full state to a player as they join
-- ---------------------------------------------------------------------------
if FSBaseMission ~= nil and FSBaseMission.sendInitialClientState ~= nil then
    FSBaseMission.sendInitialClientState = Utils.appendedFunction(FSBaseMission.sendInitialClientState,
        function(mission, connection, user, farm)
            if g_nxTenancy ~= nil and connection ~= nil then
                connection:sendEvent(NXTenancySyncEvent.new())
            end
        end)
end
