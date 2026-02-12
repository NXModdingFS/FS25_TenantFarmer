LeaseManager = {}
LeaseManager.name = "LeaseManager"

-- Default settings
LeaseManager.DEFAULT_PRICE_MULTIPLIER = 1.0  -- 1% of farmland value per year
LeaseManager.DEFAULT_MIN_DURATION = 12       -- Minimum 12 months lease

function LeaseManager:new()
    local self = setmetatable({}, { __index = LeaseManager })
    
    self.priceMultiplier = LeaseManager.DEFAULT_PRICE_MULTIPLIER
    self.minDuration = LeaseManager.DEFAULT_MIN_DURATION
    self.activeLeases = {}
    
    if NXTenantFarmer.debug then
        print("--- LeaseManager initialized")
    end
    
    return self
end

--- Calculate the monthly lease price for a farmland
-- @param farmlandId number The ID of the farmland
-- @return number The monthly lease cost
function LeaseManager:calculateLeasePrice(farmlandId)
    local farmland = g_farmlandManager:getFarmlandById(farmlandId)
    
    if farmland == nil then
        if NXTenantFarmer.debug then
            print("--- LeaseManager: Farmland not found: " .. tostring(farmlandId))
        end
        return 0
    end
    
    -- Calculate monthly price: (base price * multiplier%) / 12 months
    local monthlyPrice = farmland.price * self:getPriceMultiplier()
    
    return monthlyPrice
end

--- Get the price multiplier as a decimal (for monthly calculation)
-- @return number The price multiplier divided by 100 and 12
function LeaseManager:getPriceMultiplier()
    return (self.priceMultiplier / 100) / 12
end

--- Calculate yearly lease cost
-- @param farmlandId number The ID of the farmland
-- @return number The yearly lease cost
function LeaseManager:calculateYearlyLeasePrice(farmlandId)
    local monthlyPrice = self:calculateLeasePrice(farmlandId)
    return monthlyPrice * 12
end

--- Get formatted lease price string for display
-- @param farmlandId number The ID of the farmland
-- @param includePerMonth boolean Whether to add "/mo" suffix
-- @return string Formatted price string
function LeaseManager:getFormattedLeasePrice(farmlandId, includePerMonth)
    local price = self:calculateLeasePrice(farmlandId)
    local formattedPrice = g_i18n:formatMoney(price, 0, true, true)
    
    if includePerMonth then
        formattedPrice = formattedPrice .. "/mo"
    end
    
    return formattedPrice
end

--- Check if a farmland is currently leased
-- @param farmlandId number The ID of the farmland
-- @return boolean True if the farmland is leased
function LeaseManager:isFarmlandLeased(farmlandId)
    return self.activeLeases[farmlandId] ~= nil
end

--- Create a new lease agreement
-- @param farmlandId number The ID of the farmland
-- @param farmId number The ID of the farm leasing the land
-- @param monthlyPrice number The monthly lease price
function LeaseManager:createLease(farmlandId, farmId, monthlyPrice)
    if self.activeLeases[farmlandId] then
        if NXTenantFarmer.debug then
            print("--- LeaseManager: Farmland already leased: " .. tostring(farmlandId))
        end
        return false
    end
    
    if NXTenantFarmer.debug then
        print("=== LeaseManager:createLease() ===")
        print(string.format("  Farmland ID: %d", farmlandId))
        print(string.format("  Farm ID: %d", farmId))
        print(string.format("  Monthly Price: %s", g_i18n:formatMoney(monthlyPrice, 0, true, true)))
    end
    
    -- ✅ CRITICAL FIX: Transfer land ownership to give the player access to work the land!
    local farmlandOwner = g_farmlandManager:getFarmlandOwner(farmlandId)
    
    if NXTenantFarmer.debug then
        print(string.format("  Previous Owner: %d", farmlandOwner))
    end
    
    -- This is what actually gives you access to the land
    g_farmlandManager:setLandOwnership(farmlandId, farmId)
    
    -- Verify ownership changed
    local newOwner = g_farmlandManager:getFarmlandOwner(farmlandId)
    if NXTenantFarmer.debug then
        print(string.format("  New Owner: %d", newOwner))
        if newOwner == farmId then
            print("  ✅ Ownership successfully transferred!")
        else
            print(string.format("  ❌ ERROR: Ownership transfer failed! Current owner: %d", newOwner))
        end
    end
    
    -- Notify about property changes
    if farmlandOwner ~= FarmlandManager.NO_OWNER_FARM_ID then
        g_messageCenter:publish(MessageType.FARM_PROPERTY_CHANGED, farmlandOwner)
    end
    if farmId ~= FarmlandManager.NO_OWNER_FARM_ID then
        g_messageCenter:publish(MessageType.FARM_PROPERTY_CHANGED, farmId)
    end
    
    -- Create the lease record
    self.activeLeases[farmlandId] = {
        farmlandId = farmlandId,
        farmId = farmId,
        monthlyPrice = monthlyPrice,
        duration = 0,
        startMonth = g_currentMission.environment.currentDayInPeriod,
        originalOwner = farmlandOwner  -- Store original owner to restore on termination
    }
    
    if NXTenantFarmer.debug then
        print("--- LeaseManager: Created lease for farmland " .. farmlandId .. " at " .. monthlyPrice .. "/mo")
        print("=== End createLease() ===")
    end
    
    return true
end

--- Terminate a lease agreement
-- @param farmlandId number The ID of the farmland
function LeaseManager:terminateLease(farmlandId)
    if not self.activeLeases[farmlandId] then
        if NXTenantFarmer.debug then
            print("--- LeaseManager: No active lease found for farmland: " .. tostring(farmlandId))
        end
        return false
    end
    
    local lease = self.activeLeases[farmlandId]
    
    if NXTenantFarmer.debug then
        print("=== LeaseManager:terminateLease() ===")
        print(string.format("  Farmland ID: %d", farmlandId))
        print(string.format("  Current Owner (tenant): %d", lease.farmId))
        print(string.format("  Original Owner: %d", lease.originalOwner or FarmlandManager.NO_OWNER_FARM_ID))
    end
    
    -- ✅ CRITICAL: Return ownership to original owner (or NO_OWNER)
    local returnToOwner = lease.originalOwner or FarmlandManager.NO_OWNER_FARM_ID
    g_farmlandManager:setLandOwnership(farmlandId, returnToOwner)
    
    -- Notify about property changes
    g_messageCenter:publish(MessageType.FARM_PROPERTY_CHANGED, lease.farmId)
    if returnToOwner ~= FarmlandManager.NO_OWNER_FARM_ID then
        g_messageCenter:publish(MessageType.FARM_PROPERTY_CHANGED, returnToOwner)
    end
    
    self.activeLeases[farmlandId] = nil
    
    if NXTenantFarmer.debug then
        print("--- LeaseManager: Terminated lease for farmland " .. farmlandId)
        print("=== End terminateLease() ===")
    end
    
    return true
end

--- Get lease information for a farmland
-- @param farmlandId number The ID of the farmland
-- @return table The lease information or nil
function LeaseManager:getLeaseInfo(farmlandId)
    return self.activeLeases[farmlandId]
end

--- Update lease duration (called monthly via MessageType.PERIOD_CHANGED)
function LeaseManager:onMonthChanged()
    if NXTenantFarmer.debug then
        print("=== LeaseManager:onMonthChanged() ===")
        print(string.format("  Active leases: %d", self:getActiveLeaseCount()))
        print(string.format("  Current mission exists: %s", g_currentMission and "✅" or "❌"))
    end
    
    if not g_currentMission then
        print("❌ ERROR: g_currentMission is nil, cannot process lease payments!")
        return
    end
    
    for farmlandId, lease in pairs(self.activeLeases) do
        lease.duration = lease.duration + 1
        
        if NXTenantFarmer.debug then
            print(string.format("  Processing Farmland %d (month %d):", farmlandId, lease.duration))
        end
        
        -- Charge the monthly fee
        local balanceBefore = g_currentMission:getMoney(lease.farmId)
        
        -- Use custom MoneyType if available, otherwise use PURCHASE_FARMLAND
        local moneyType = MoneyType.FIELD_LEASE or MoneyType.PURCHASE_FARMLAND
        
        if NXTenantFarmer.debug then
            print(string.format("    Farm ID: %d", lease.farmId))
            print(string.format("    Balance before: %s", g_i18n:formatMoney(balanceBefore, 0, true, true)))
            print(string.format("    Charging: %s", g_i18n:formatMoney(lease.monthlyPrice, 0, true, true)))
            print(string.format("    MoneyType: %s", moneyType))
        end
        
        -- Deduct the lease payment
        local success = g_currentMission:addMoney(
            -lease.monthlyPrice, 
            lease.farmId, 
            moneyType, 
            true,   -- showNotification
            true    -- updateFinanceStats
        )
        
        local balanceAfter = g_currentMission:getMoney(lease.farmId)
        
        if NXTenantFarmer.debug then
            print(string.format("    Balance after: %s", g_i18n:formatMoney(balanceAfter, 0, true, true)))
            print(string.format("    Deduction amount: %s", g_i18n:formatMoney(balanceBefore - balanceAfter, 0, true, true)))
            print(string.format("    Success: %s", success and "✅" or "❌"))
            
            if math.abs((balanceBefore - balanceAfter) - lease.monthlyPrice) > 0.01 then
                print("    ⚠️  WARNING: Deducted amount doesn't match expected!")
            end
        end
    end
    
    if NXTenantFarmer.debug then
        print("=== End onMonthChanged() ===")
    end
end

--- Get the number of active leases
-- @return number Count of active leases
function LeaseManager:getActiveLeaseCount()
    local count = 0
    for _ in pairs(self.activeLeases) do
        count = count + 1
    end
    return count
end

--- Set the price multiplier
-- @param multiplier number The new price multiplier (percentage)
function LeaseManager:setPriceMultiplier(multiplier)
    self.priceMultiplier = multiplier
    
    if NXTenantFarmer.debug then
        print("--- LeaseManager: Price multiplier set to " .. multiplier .. "%")
    end
end

--- Set the minimum lease duration
-- @param duration number The minimum duration in months
function LeaseManager:setMinDuration(duration)
    self.minDuration = duration
    
    if NXTenantFarmer.debug then
        print("--- LeaseManager: Minimum duration set to " .. duration .. " months")
    end
end

--- Get all leasable farmlands (not owned by player)
-- @param farmId number The player's farm ID
-- @return table Array of farmland IDs available for lease
function LeaseManager:getLeasableFarmlands(farmId)
    local leasableFarmlands = {}
    
    for farmlandId, farmland in pairs(g_farmlandManager:getFarmlands()) do
        local owner = g_farmlandManager:getFarmlandOwner(farmlandId)
        
        -- Available if: no owner OR owned by NPC (not player's farm)
        if owner == FarmlandManager.NO_OWNER_FARM_ID or 
           (owner ~= farmId and owner ~= FarmlandManager.NO_OWNER_FARM_ID) then
            table.insert(leasableFarmlands, farmlandId)
        end
    end
    
    return leasableFarmlands
end

--- Save lease data
function LeaseManager:saveToXMLFile(xmlFile, key)
    xmlFile:setFloat(key .. "#priceMultiplier", self.priceMultiplier)
    xmlFile:setInt(key .. "#minDuration", self.minDuration)
    
    local index = 0
    for farmlandId, lease in pairs(self.activeLeases) do
        local leaseKey = string.format("%s.lease(%d)", key, index)
        xmlFile:setInt(leaseKey .. "#farmlandId", lease.farmlandId)
        xmlFile:setInt(leaseKey .. "#farmId", lease.farmId)
        xmlFile:setFloat(leaseKey .. "#monthlyPrice", lease.monthlyPrice)
        xmlFile:setInt(leaseKey .. "#duration", lease.duration)
        xmlFile:setInt(leaseKey .. "#startMonth", lease.startMonth)
        xmlFile:setInt(leaseKey .. "#originalOwner", lease.originalOwner or FarmlandManager.NO_OWNER_FARM_ID)
        index = index + 1
    end
    
    if NXTenantFarmer.debug then
        print("--- LeaseManager: Saved " .. index .. " active leases")
    end
end

--- Load lease data and restore land ownership
function LeaseManager:loadFromXMLFile(xmlFile, key)
    self.priceMultiplier = xmlFile:getFloat(key .. "#priceMultiplier", LeaseManager.DEFAULT_PRICE_MULTIPLIER)
    self.minDuration = xmlFile:getInt(key .. "#minDuration", LeaseManager.DEFAULT_MIN_DURATION)
    
    local index = 0
    while true do
        local leaseKey = string.format("%s.lease(%d)", key, index)
        
        if not xmlFile:hasProperty(leaseKey) then
            break
        end
        
        local farmlandId = xmlFile:getInt(leaseKey .. "#farmlandId")
        local farmId = xmlFile:getInt(leaseKey .. "#farmId")
        local originalOwner = xmlFile:getInt(leaseKey .. "#originalOwner", FarmlandManager.NO_OWNER_FARM_ID)
        
        self.activeLeases[farmlandId] = {
            farmlandId = farmlandId,
            farmId = farmId,
            monthlyPrice = xmlFile:getFloat(leaseKey .. "#monthlyPrice"),
            duration = xmlFile:getInt(leaseKey .. "#duration"),
            startMonth = xmlFile:getInt(leaseKey .. "#startMonth"),
            originalOwner = originalOwner,
            isLease = true  -- ✅ Mark as lease on load
        }
        
        -- ✅ CRITICAL: Restore land ownership on load
        g_farmlandManager:setLandOwnership(farmlandId, farmId)
        
        if NXTenantFarmer.debug then
            print(string.format("  Restored lease: Farmland %d → Farm %d", farmlandId, farmId))
        end
        
        index = index + 1
    end
    
    if NXTenantFarmer.debug then
        print("--- LeaseManager: Loaded " .. index .. " active leases")
    end
end
-- ========================================================================
-- InGameMenuMapFrame Extension - Prevent Selling Leased Fields
-- ========================================================================

--- Hook into InGameMenuMapFrame to hide sell button for leased fields
-- This prevents users from selling leased farmlands by removing the UI option
local function setMapInputContext_Extension(self, superFunc, enterVehicleActive, resetVehicleActive, sellVehicleActive, visitPlaceActive, setMarkerActive, removeMarkerActive, buyFarmlandActive, sellFarmlandActive, manageActive)
    
    -- ✅ CRITICAL: Prevent selling leased farmlands
    if sellFarmlandActive and self.selectedFarmland ~= nil then
        local selectedFarmland = self.selectedFarmland
        
        -- Check if this farmland is leased by the player
        if NXTenantFarmer and NXTenantFarmer.leaseManager then
            local lease = NXTenantFarmer.leaseManager:getLeaseInfo(selectedFarmland.id)
            
            -- If there's an active lease for this farmland
            if lease ~= nil and lease.isLease then
                -- Hide the sell button by setting sellFarmlandActive to false
                sellFarmlandActive = false
                
                if NXTenantFarmer.debug then
                    print(string.format("--- LeaseManager: Disabled sell button for leased farmland %d", selectedFarmland.id))
                end
            end
        end
    end
    
    -- Call the original function with potentially modified sellFarmlandActive
    superFunc(self, enterVehicleActive, resetVehicleActive, sellVehicleActive, visitPlaceActive, setMarkerActive, removeMarkerActive, buyFarmlandActive, sellFarmlandActive, manageActive)
end

-- Apply the hook
InGameMenuMapFrame.setMapInputContext = Utils.overwrittenFunction(
    InGameMenuMapFrame.setMapInputContext, 
    setMapInputContext_Extension
)

if NXTenantFarmer and NXTenantFarmer.debug then
    print("--- LeaseManager: Hooked InGameMenuMapFrame.setMapInputContext to prevent selling leased farmlands")
end