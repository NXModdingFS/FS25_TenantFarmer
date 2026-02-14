FieldLeaseAgreement = {}
local FieldLeaseAgreement_mt = Class(FieldLeaseAgreement, Object)
InitObjectClass(FieldLeaseAgreement, "FieldLeaseAgreement")

function FieldLeaseAgreement.new(isServer, isClient, customMt)
    local self = Object.new(isServer, isClient, customMt or FieldLeaseAgreement_mt)

    -- Dirty flag for network synchronization
    self.durationDirtyFlag = self:getNextDirtyFlag()

    return self
end

--- Update the lease duration (called monthly)
function FieldLeaseAgreement:updateDuration()
    self.duration = self.duration + 1
    self:raiseDirtyFlags(self.durationDirtyFlag)
end

--- Load lease data from XML file
function FieldLeaseAgreement:loadFromXMLFile(xmlFile, key)
    self.farmlandId = xmlFile:getInt(key.."#farmlandId")
    self.farmId = xmlFile:getInt(key.."#farmId")
    self.price = xmlFile:getInt(key.."#price")
    self.duration = xmlFile:getInt(key.."#duration")
    self.originalOwner = xmlFile:getInt(key.."#originalOwner", FarmlandManager.NO_OWNER_FARM_ID)
    return true
end

--- Save lease data to XML file
function FieldLeaseAgreement:saveToXMLFile(xmlFile, key)
    xmlFile:setInt(key.."#farmlandId", self.farmlandId)
    xmlFile:setInt(key.."#farmId", self.farmId)
    xmlFile:setInt(key.."#price", self.price)
    xmlFile:setInt(key.."#duration", self.duration)
    xmlFile:setInt(key.."#originalOwner", self.originalOwner or FarmlandManager.NO_OWNER_FARM_ID)
end

--- Read lease data from network stream (multiplayer)
function FieldLeaseAgreement:readStream(streamId, connection)
    FieldLeaseAgreement:superClass().readStream(self, streamId, connection)

    self.farmlandId = streamReadInt32(streamId)
    self.farmId = streamReadInt32(streamId)
    self.price = streamReadInt32(streamId)
    self.duration = streamReadInt32(streamId)
    self.originalOwner = streamReadInt32(streamId)

    -- Register with the global lease manager
    g_leaseManager.fieldLeaseAgreements[self.farmlandId] = self
end

--- Write lease data to network stream (multiplayer)
function FieldLeaseAgreement:writeStream(streamId, connection)
    FieldLeaseAgreement:superClass().writeStream(self, streamId, connection)

    streamWriteInt32(streamId, self.farmlandId)
    streamWriteInt32(streamId, self.farmId)
    streamWriteInt32(streamId, self.price)
    streamWriteInt32(streamId, self.duration)
    streamWriteInt32(streamId, self.originalOwner or FarmlandManager.NO_OWNER_FARM_ID)
end

--- Read update stream (sync changes to clients)
function FieldLeaseAgreement:readUpdateStream(streamId, timestamp, connection)
    FieldLeaseAgreement:superClass().readUpdateStream(self, streamId, timestamp, connection)

    if streamReadBool(streamId) then
        self.duration = streamReadInt32(streamId)
    end
end

--- Write update stream (send changes to clients)
function FieldLeaseAgreement:writeUpdateStream(streamId, connection, dirtyMask)
    FieldLeaseAgreement:superClass().writeUpdateStream(self, streamId, connection, dirtyMask)

    if streamWriteBool(streamId, bit32.band(dirtyMask, self.durationDirtyFlag) ~= 0) then
        streamWriteInt32(streamId, self.duration)
    end
end

if NXTenantFarmer and NXTenantFarmer.debug then
    print("--- FieldLeaseAgreement class loaded")
end