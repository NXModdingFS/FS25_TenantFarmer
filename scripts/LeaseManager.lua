LeaseManager = {}
local LeaseManager_mt = Class(LeaseManager, AbstractManager)

-- Default settings
LeaseManager.priceMultiplier = 1.0
LeaseManager.minDuration = 12

function LeaseManager.new(customMt)
    local self = AbstractManager.new(customMt or LeaseManager_mt)

    self.fieldLeaseAgreements = {}
    self.priceMultiplier = LeaseManager.priceMultiplier
    self.minDuration = LeaseManager.minDuration

    -- ✅ Subscribe to period changes (exactly like working mod)
    g_messageCenter:subscribe(MessageType.PERIOD_CHANGED, self.onPeriodChanged, self)

    if NXTenantFarmer and NXTenantFarmer.debug then
        print("--- LeaseManager initialized")
        print("--- LeaseManager: Subscribed to PERIOD_CHANGED for automatic lease payments")
    end

    return self
end

--- Create a new lease agreement (exactly like working mod)
-- @param farmlandId number The ID of the farmland
-- @param farmId number The ID of the farm leasing the land
-- @param price number The monthly lease price
function LeaseManager:lease(farmlandId, farmId, price)
    if NXTenantFarmer and NXTenantFarmer.debug then
        print("=== LeaseManager:lease() ===")
        print(string.format("  Farmland ID: %d", farmlandId))
        print(string.format("  Farm ID: %d", farmId))
        print(string.format("  Monthly Price: %s", g_i18n:formatMoney(price, 0, true, true)))
    end

    -- Transfer land ownership to the tenant
    local farmlandOwner = g_farmlandManager:getFarmlandOwner(farmlandId)
    
    if NXTenantFarmer and NXTenantFarmer.debug then
        print(string.format("  Previous Owner: %d", farmlandOwner))
    end
    
    g_farmlandManager:setLandOwnership(farmlandId, farmId)
    
    -- Notify about property changes
    if farmlandOwner ~= FarmlandManager.NO_OWNER_FARM_ID then
        g_messageCenter:publish(MessageType.FARM_PROPERTY_CHANGED, farmlandOwner)
    end
    if farmId ~= FarmlandManager.NO_OWNER_FARM_ID then
        g_messageCenter:publish(MessageType.FARM_PROPERTY_CHANGED, farmId)
    end

    -- Only create the lease object on the server
    if not g_currentMission:getIsServer() then
        if NXTenantFarmer and NXTenantFarmer.debug then
            print("  Skipping lease creation (not server)")
        end
        return
    end

    -- Create the FieldLeaseAgreement object (networked game object)
    local fieldLeaseAgreement = FieldLeaseAgreement.new(
        g_currentMission:getIsServer(), 
        g_currentMission:getIsClient()
    )

    fieldLeaseAgreement.farmlandId = farmlandId
    fieldLeaseAgreement.farmId = farmId
    fieldLeaseAgreement.price = price
    fieldLeaseAgreement.duration = 0
    fieldLeaseAgreement.originalOwner = farmlandOwner
    
    -- Register the object with the game engine (enables networking)
    fieldLeaseAgreement:register()

    self.fieldLeaseAgreements[farmlandId] = fieldLeaseAgreement
    
    if NXTenantFarmer and NXTenantFarmer.debug then
        print(string.format("  ✅ Lease created and registered as game object"))
        print("=== End lease() ===")
    end
end

--- Terminate a lease agreement (exactly like working mod)
-- @param farmlandId number The ID of the farmland
-- @param farmId number The ID to return ownership to (use NO_OWNER_FARM_ID for NPC)
function LeaseManager:terminateLease(farmlandId, farmId)
    if NXTenantFarmer and NXTenantFarmer.debug then
        print("=== LeaseManager:terminateLease() ===")
        print(string.format("  Farmland ID: %d", farmlandId))
        print(string.format("  Return to Farm ID: %d", farmId))
    end

    local farmlandOwner = g_farmlandManager:getFarmlandOwner(farmlandId)
    
    -- Transfer ownership back
    g_farmlandManager:setLandOwnership(farmlandId, farmId)
    
    -- Notify about property changes
    if farmlandOwner ~= FarmlandManager.NO_OWNER_FARM_ID then
        g_messageCenter:publish(MessageType.FARM_PROPERTY_CHANGED, farmlandOwner)
    end
    if farmId ~= FarmlandManager.NO_OWNER_FARM_ID then
        g_messageCenter:publish(MessageType.FARM_PROPERTY_CHANGED, farmId)
    end
    
    -- Delete the lease object
    local fieldLeaseAgreement = self.fieldLeaseAgreements[farmlandId]
    if fieldLeaseAgreement ~= nil then
        fieldLeaseAgreement:delete()
    end
    self.fieldLeaseAgreements[farmlandId] = nil
    
    if NXTenantFarmer and NXTenantFarmer.debug then
        print("  ✅ Lease terminated and object deleted")
        print("=== End terminateLease() ===")
    end
end

--- Process monthly lease payments (exactly like working mod)
function LeaseManager:onPeriodChanged()
    if NXTenantFarmer and NXTenantFarmer.debug then
        print("=== LeaseManager:onPeriodChanged() ===")
        print(string.format("  Active leases: %d", self:getActiveLeaseCount()))
    end

    -- Only process on server
    if not g_currentMission:getIsServer() then
        if NXTenantFarmer and NXTenantFarmer.debug then
            print("  ⚠️  Skipping: Not server")
        end
        return
    end

    for farmlandId, leaseAgreement in pairs(self.fieldLeaseAgreements) do
        if NXTenantFarmer and NXTenantFarmer.debug then
            print(string.format("  Processing Farmland %d (month %d):", farmlandId, leaseAgreement.duration))
            print(string.format("    Charging: %s", g_i18n:formatMoney(leaseAgreement.price, 0, true, true)))
        end
        
        -- Charge the monthly fee
        g_currentMission:addMoney(
            -leaseAgreement.price, 
            leaseAgreement.farmId, 
            MoneyType.FIELD_LEASE, 
            true,   -- showNotification
            true    -- updateFinanceStats
        )
        
        -- Update duration (this also syncs to clients via dirty flags)
        leaseAgreement:updateDuration()
        
        if NXTenantFarmer and NXTenantFarmer.debug then
            print(string.format("    ✅ Payment processed, duration now: %d months", leaseAgreement.duration))
        end
    end

    if NXTenantFarmer and NXTenantFarmer.debug then
        print("=== End onPeriodChanged() ===")
    end
end

--- Calculate the monthly lease price for a farmland
-- @param farmlandId number The ID of the farmland
-- @return number The monthly lease price
function LeaseManager:priceForFarmland(farmlandId)
    local farmland = g_farmlandManager:getFarmlandById(farmlandId)
    return farmland.price * self:getPriceMultiplier()
end

--- Get the price multiplier as a decimal for monthly calculation
-- @return number The price multiplier (percentage / 100 / 12)
function LeaseManager:getPriceMultiplier()
    return (self.priceMultiplier / 100) / 12
end

--- Get a lease agreement for a specific farmland
-- @param farmlandId number The ID of the farmland
-- @return FieldLeaseAgreement The lease agreement or nil
function LeaseManager:getLeaseAgreement(farmlandId)
    return self.fieldLeaseAgreements[farmlandId]
end

--- Check if a farmland is currently leased
-- @param farmlandId number The ID of the farmland
-- @return boolean True if leased
function LeaseManager:isFarmlandLeased(farmlandId)
    return self.fieldLeaseAgreements[farmlandId] ~= nil
end

--- Update the price multiplier
-- @param multiplier number The new multiplier percentage
function LeaseManager:updatePriceMultiplier(multiplier)
    if multiplier == self.priceMultiplier then
        return
    end
    self.priceMultiplier = multiplier
end

--- Update the minimum lease duration
-- @param minDuration number The new minimum duration in months
function LeaseManager:updateMinDuration(minDuration)
    if minDuration == self.minDuration then
        return
    end
    self.minDuration = minDuration
end

--- Get the number of active leases
-- @return number Count of active leases
function LeaseManager:getActiveLeaseCount()
    local count = 0
    for _ in pairs(self.fieldLeaseAgreements) do
        count = count + 1
    end
    return count
end

--- Calculate lease price (for backward compatibility with your existing code)
-- @param farmlandId number The ID of the farmland
-- @return number The monthly lease price
function LeaseManager:calculateLeasePrice(farmlandId)
    return self:priceForFarmland(farmlandId)
end

--- Create lease (wrapper for your existing code)
-- @param farmlandId number The ID of the farmland
-- @param farmId number The ID of the farm leasing
-- @param monthlyPrice number The monthly price
-- @return boolean Success
function LeaseManager:createLease(farmlandId, farmId, monthlyPrice)
    if self:isFarmlandLeased(farmlandId) then
        if NXTenantFarmer and NXTenantFarmer.debug then
            print("--- LeaseManager: Farmland already leased: " .. tostring(farmlandId))
        end
        return false
    end
    
    self:lease(farmlandId, farmId, monthlyPrice)
    return true
end

--- Get lease info (for backward compatibility)
-- @param farmlandId number The ID of the farmland
-- @return table Lease info structure
function LeaseManager:getLeaseInfo(farmlandId)
    local agreement = self:getLeaseAgreement(farmlandId)
    if not agreement then
        return nil
    end
    
    -- Return structure compatible with your existing code
    return {
        farmlandId = agreement.farmlandId,
        farmId = agreement.farmId,
        monthlyPrice = agreement.price,
        duration = agreement.duration,
        originalOwner = agreement.originalOwner,
        isLease = true
    }
end

-- ========================================================================
-- SAVE/LOAD SYSTEM (exactly like working mod)
-- ========================================================================

--- Save all lease agreements to XML
function LeaseManager.saveToXMLFile()
    local savegameDirectory = g_currentMission.missionInfo.savegameDirectory

    if savegameDirectory ~= nil then
        local saveGamePath = savegameDirectory.."/nxTenantFarmer.xml"
        local key = "nxTenantFarmer"
        local xmlFile = XMLFile.create("nxTenantFarmer", saveGamePath, key)

        if xmlFile ~= nil then
            -- Save settings
            xmlFile:setFloat(key.."#priceMultiplier", g_leaseManager.priceMultiplier)
            xmlFile:setInt(key.."#minDuration", g_leaseManager.minDuration)

            -- Save all lease agreements
            local index = 0
            for _, fieldLeaseAgreement in pairs(g_leaseManager.fieldLeaseAgreements) do
                local leaseKey = string.format(key..".fieldLeaseAgreement(%d)", index)
                fieldLeaseAgreement:saveToXMLFile(xmlFile, leaseKey)
                index = index + 1
            end

            xmlFile:save()
            xmlFile:delete()
            
            if NXTenantFarmer and NXTenantFarmer.debug then
                print(string.format("--- LeaseManager: Saved %d lease agreements to %s", index, saveGamePath))
            end
        end
    end
end

--- Load all lease agreements from XML
function LeaseManager.loadFromXMLFile()
    local savegameDirectory = g_currentMission.missionInfo.savegameDirectory

    if savegameDirectory ~= nil then
        local filename = savegameDirectory.."/nxTenantFarmer.xml"
        local key = "nxTenantFarmer"
        local xmlFile = XMLFile.loadIfExists("nxTenantFarmer", filename, key)

        if xmlFile ~= nil then
            -- Load settings
            g_leaseManager.priceMultiplier = xmlFile:getFloat(key.."#priceMultiplier", LeaseManager.priceMultiplier)
            g_leaseManager.minDuration = xmlFile:getInt(key.."#minDuration", LeaseManager.minDuration)

            -- Load all lease agreements
            local index = 0
            while true do
                local leaseKey = string.format(key..".fieldLeaseAgreement(%d)", index)

                if not xmlFile:hasProperty(leaseKey) then
                    break
                end

                -- Create and load the lease agreement object
                local fieldLeaseAgreement = FieldLeaseAgreement.new(true, g_client ~= nil)
                if fieldLeaseAgreement:loadFromXMLFile(xmlFile, leaseKey) then
                    -- Register the object with the game
                    fieldLeaseAgreement:register()
                    
                    -- Restore land ownership
                    g_farmlandManager:setLandOwnership(
                        fieldLeaseAgreement.farmlandId, 
                        fieldLeaseAgreement.farmId
                    )
                    
                    -- Add to manager
                    g_leaseManager.fieldLeaseAgreements[fieldLeaseAgreement.farmlandId] = fieldLeaseAgreement
                    
                    if NXTenantFarmer and NXTenantFarmer.debug then
                        print(string.format("  Restored lease: Farmland %d → Farm %d (Duration: %d months)", 
                            fieldLeaseAgreement.farmlandId, 
                            fieldLeaseAgreement.farmId,
                            fieldLeaseAgreement.duration))
                    end
                else
                    fieldLeaseAgreement:delete()
                end

                index = index + 1
            end
            
            xmlFile:delete()
            
            if NXTenantFarmer and NXTenantFarmer.debug then
                print(string.format("--- LeaseManager: Loaded %d lease agreements from %s", index, filename))
            end
        end
    end
end

-- Hook into the save/load system (exactly like working mod)
FSCareerMissionInfo.saveToXMLFile = Utils.appendedFunction(
    FSCareerMissionInfo.saveToXMLFile, 
    LeaseManager.saveToXMLFile
)

Mission00.loadItemsFinished = Utils.appendedFunction(
    Mission00.loadItemsFinished, 
    LeaseManager.loadFromXMLFile
)

-- ========================================================================
-- PREVENT SELLING LEASED FIELDS
-- ========================================================================

--- Hook into InGameMenuMapFrame to hide sell button for leased fields
local function setMapInputContext_Extension(self, superFunc, enterVehicleActive, resetVehicleActive, sellVehicleActive, visitPlaceActive, setMarkerActive, removeMarkerActive, buyFarmlandActive, sellFarmlandActive, manageActive)
    
    -- Prevent selling leased farmlands
    if sellFarmlandActive and self.selectedFarmland ~= nil then
        local selectedFarmland = self.selectedFarmland
        
        -- Check if this farmland is leased
        if g_leaseManager then
            local leaseAgreement = g_leaseManager:getLeaseAgreement(selectedFarmland.id)
            
            if leaseAgreement ~= nil then
                -- Hide the sell button
                sellFarmlandActive = false
                
                if NXTenantFarmer and NXTenantFarmer.debug then
                    print(string.format("--- LeaseManager: Disabled sell button for leased farmland %d", selectedFarmland.id))
                end
            end
        end
    end
    
    -- Call the original function
    superFunc(self, enterVehicleActive, resetVehicleActive, sellVehicleActive, visitPlaceActive, setMarkerActive, removeMarkerActive, buyFarmlandActive, sellFarmlandActive, manageActive)
end

InGameMenuMapFrame.setMapInputContext = Utils.overwrittenFunction(
    InGameMenuMapFrame.setMapInputContext, 
    setMapInputContext_Extension
)

-- ========================================================================
-- CREATE GLOBAL MANAGER INSTANCE (exactly like working mod)
-- ========================================================================

if NXTenantFarmer and NXTenantFarmer.debug then
    print("--- LeaseManager: Creating global g_leaseManager instance")
end

g_leaseManager = LeaseManager.new()

if NXTenantFarmer and NXTenantFarmer.debug then
    print("--- LeaseManager: Global instance created successfully")
end