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
    
    self.activeLeases[farmlandId] = {
        farmlandId = farmlandId,
        farmId = farmId,
        monthlyPrice = monthlyPrice,
        duration = 0,
        startMonth = g_currentMission.environment.currentDayInPeriod
    }
    
    if NXTenantFarmer.debug then
        print("--- LeaseManager: Created lease for farmland " .. farmlandId .. " at " .. monthlyPrice .. "/mo")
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
    
    self.activeLeases[farmlandId] = nil
    
    if NXTenantFarmer.debug then
        print("--- LeaseManager: Terminated lease for farmland " .. farmlandId)
    end
    
    return true
end

--- Get lease information for a farmland
-- @param farmlandId number The ID of the farmland
-- @return table The lease information or nil
function LeaseManager:getLeaseInfo(farmlandId)
    return self.activeLeases[farmlandId]
end

--- Update lease duration (called monthly)
function LeaseManager:onMonthChanged()
    for farmlandId, lease in pairs(self.activeLeases) do
        lease.duration = lease.duration + 1
        
        -- Charge the monthly fee
        if g_currentMission then
            g_currentMission:addMoney(
                -lease.monthlyPrice, 
                lease.farmId, 
                MoneyType.PURCHASE_FARMLAND, 
                true, 
                true
            )
        end
        
        if NXTenantFarmer.debug then
            print(string.format("--- LeaseManager: Charged $%d for farmland %d (month %d)", 
                lease.monthlyPrice, farmlandId, lease.duration))
        end
    end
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
        index = index + 1
    end
end

--- Load lease data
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
        self.activeLeases[farmlandId] = {
            farmlandId = farmlandId,
            farmId = xmlFile:getInt(leaseKey .. "#farmId"),
            monthlyPrice = xmlFile:getFloat(leaseKey .. "#monthlyPrice"),
            duration = xmlFile:getInt(leaseKey .. "#duration"),
            startMonth = xmlFile:getInt(leaseKey .. "#startMonth")
        }
        
        index = index + 1
    end
    
    if NXTenantFarmer.debug then
        print("--- LeaseManager: Loaded " .. index .. " active leases")
    end
end