-- FieldManager.lua
-- Handles all field data fetching, processing, and sorting logic
-- Separates business logic from UI code

FieldManager = {}
FieldManager.debug = true

-- Initialize the manager
function FieldManager:new()
    local instance = {
        farmlands = {},
        leaseFields = {},
        rentedFields = {},
        sortColumn = "number",
        sortAscending = true,
        leaseSortColumn = "number",
        leaseSortAscending = true
    }
    setmetatable(instance, self)
    self.__index = self
    return instance
end

-- ========================================
-- FIELD DATA FETCHING
-- ========================================

--- Fetch all fields owned by the current player
function FieldManager:fetchPlayerFields()
    self.farmlands = {}
    
    if not g_farmlandManager or not g_farmlandManager.farmlands then 
        return self.farmlands 
    end
    
    local playerFarmId = g_currentMission:getFarmId()
    
    for _, farmland in pairs(g_farmlandManager.farmlands) do
        if farmland.showOnFarmlandsScreen 
           and farmland.farmId == playerFarmId 
           and playerFarmId ~= FarmManager.SPECTATOR_FARM_ID then
            
            local farmName, farmColor, sectionName, sectionOrder = self:getFarmNameAndColor(farmland)
            local entry = {
                farmName     = farmName,
                farmColor    = farmColor,
                farmland     = farmland,
                sectionName  = sectionName,
                sectionOrder = sectionOrder
            }
            
            entry.farmlandArea = farmland.areaInHa
            
            if farmland.field ~= nil then
                entry.fieldArea = farmland.field.areaHa
                local x, z = farmland.field:getCenterOfFieldWorldPosition()
                local fruitTypeIndexPos, _ = FSDensityMapUtil.getFruitTypeIndexAtWorldPos(x, z)
                if fruitTypeIndexPos ~= nil then
                    local fruitTypePos = g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndexPos)
                    entry.cropName = fruitTypePos.fillType.title
                else
                    entry.cropName = "--"
                end
            else
                entry.fieldArea = nil
                entry.cropName  = "--"
            end
            
            table.insert(self.farmlands, entry)
        end
    end
    
    self:applySorting()
    return self.farmlands
end

--- Fetch all fields NOT owned by the player (for lease manager)
function FieldManager:fetchLeaseFields()
    self.leaseFields = {}
    
    if not g_farmlandManager or not g_farmlandManager.farmlands then 
        return self.leaseFields 
    end
    
    local playerFarmId = g_currentMission:getFarmId()
    
    for _, farmland in pairs(g_farmlandManager.farmlands) do
        if farmland.showOnFarmlandsScreen and farmland.farmId ~= playerFarmId then
            
            local farmName, farmColor, sectionName, sectionOrder = self:getLeaseOwnerInfo(farmland)
            
            local entry = {
                farmName     = farmName,
                farmColor    = farmColor,
                farmland     = farmland,
                sectionName  = sectionName,
                sectionOrder = sectionOrder,
                farmlandArea = farmland.areaInHa
            }
            
            if farmland.field ~= nil then
                entry.fieldArea = farmland.field.areaHa
                local x, z = farmland.field:getCenterOfFieldWorldPosition()
                local fruitTypeIndexPos, _ = FSDensityMapUtil.getFruitTypeIndexAtWorldPos(x, z)
                if fruitTypeIndexPos ~= nil then
                    local fruitTypePos = g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndexPos)
                    entry.cropName = fruitTypePos.fillType.title
                else
                    entry.cropName = "--"
                end
            else
                entry.fieldArea = nil
                entry.cropName  = "--"
            end
            
            table.insert(self.leaseFields, entry)
        end
    end
    
    self:applyLeaseSorting()
    return self.leaseFields
end

--- Fetch rented fields (placeholder for future implementation)
function FieldManager:fetchRentedFields()
    self.rentedFields = {}
    if FieldManager.debug then
        print("--- fetchRentedFields called (placeholder - no data)")
    end
    return self.rentedFields
end

-- ========================================
-- FARM NAME AND COLOR HELPERS
-- ========================================

function FieldManager:getFarmNameAndColor(thisFarmland)
    local ownerFarmId = thisFarmland.farmId
    local farmColor   = { 1, 1, 1, 1 }
    local farmName    = ""
    local sectionName  = ""
    local sectionOrder = "9"

    if ownerFarmId == g_currentMission:getFarmId() and ownerFarmId ~= FarmManager.SPECTATOR_FARM_ID then
        farmName = g_i18n:getText("ownerYou")
        if g_currentMission.missionDynamicInfo.isMultiplayer then
            local farm = g_farmManager:getFarmById(ownerFarmId)
            if farm ~= nil then
                farmName  = farm.name .. string.format(" (%s)", g_i18n:getText("ownerYou"))
                farmColor = Farm.COLORS[farm.color]
            end
        end
        sectionName  = farmName
        sectionOrder = "1"
    elseif ownerFarmId == AccessHandler.EVERYONE or ownerFarmId == AccessHandler.NOBODY then
        farmColor = { 0.5, 0.5, 0.5, 1 }
        local npc = thisFarmland:getNPC()
        if npc ~= nil then
            farmName     = "NPC-" .. npc.title
            sectionName  = "NPC"
            sectionOrder = "7"
        else
            farmName     = g_i18n:getText("ownerUnknown")
            sectionName  = farmName
            sectionOrder = "8"
        end
    else
        local farm = g_farmManager:getFarmById(ownerFarmId)
        if farm ~= nil then
            farmName     = farm.name
            farmColor    = Farm.COLORS[farm.color]
            sectionName  = farmName
            sectionOrder = "2-" .. sectionName
        else
            farmName     = g_i18n:getText("ownerUnknown")
            farmColor    = { 0.5, 0.5, 0.5, 1 }
            sectionName  = farmName
            sectionOrder = "9"
        end
    end
    
    return farmName, farmColor, sectionName, sectionOrder
end

function FieldManager:getLeaseOwnerInfo(farmland)
    local ownerFarmId = farmland.farmId
    local farmColor   = { 0.5, 0.5, 0.5, 1 }
    local farmName    = ""
    local sectionName  = ""
    local sectionOrder = "9"

    if ownerFarmId == AccessHandler.EVERYONE or ownerFarmId == AccessHandler.NOBODY then
        local npc = farmland:getNPC()
        if npc ~= nil then
            farmName     = "NPC-" .. npc.title
            sectionName  = "NPC"
            sectionOrder = "1"
            farmColor    = { 0.9, 0.7, 0.3, 1 }
        else
            farmName     = g_i18n:getText("ownerUnknown")
            sectionName  = farmName
            sectionOrder = "2"
        end
    else
        local farm = g_farmManager:getFarmById(ownerFarmId)
        if farm ~= nil then
            farmName     = farm.name
            farmColor    = Farm.COLORS[farm.color]
            sectionName  = farmName
            sectionOrder = "3-" .. farmName
        else
            farmName     = g_i18n:getText("ownerUnknown")
            sectionName  = farmName
            sectionOrder = "9"
        end
    end

    return farmName, farmColor, sectionName, sectionOrder
end

-- ========================================
-- CROP INFO HELPER
-- ========================================

--- Get detailed crop information for a field entry
--- Returns: cropName, stateText, iconFilename
function FieldManager:getCropInfo(entry)
    local cropName = entry.cropName or "--"
    local stateText = "--"
    local iconFile = nil
    
    if entry.farmland.field == nil then
        return cropName, stateText, iconFile
    end
    
    local x, z = entry.farmland.field:getCenterOfFieldWorldPosition()
    local fruitTypeIndexPos, growthState = FSDensityMapUtil.getFruitTypeIndexAtWorldPos(x, z)
    
    if fruitTypeIndexPos == nil then
        return cropName, stateText, iconFile
    end
    
    local ft = g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndexPos)
    if not ft then
        return cropName, stateText, iconFile
    end
    
    cropName = ft.fillType.title
    iconFile = ft.fillType.hudOverlayFilename
    
    local minHarvest = ft.minHarvestingGrowthState
    local maxHarvest = ft.maxHarvestingGrowthState
    local maxGrowing = ft.minHarvestingGrowthState - 1
    local withered = ft.maxHarvestingGrowthState + 1
    
    if ft.minPreparingGrowthState >= 0 then
        maxGrowing = math.min(maxGrowing, ft.minPreparingGrowthState - 1)
    end
    if ft.maxPreparingGrowthState >= 0 then
        withered = ft.maxPreparingGrowthState + 1
    end
    
    if growthState == ft.cutState then
        stateText = g_i18n:getText("ui_growthMapCut")
    elseif growthState == withered then
        stateText = g_i18n:getText("ui_growthMapWithered")
    elseif growthState > 0 and growthState <= maxGrowing then
        stateText = g_i18n:getText("ui_growthMapGrowing")
                  .. " (" .. tostring(growthState) .. " / " .. tostring(maxHarvest) .. ")"
    elseif ft.minPreparingGrowthState >= 0
       and ft.minPreparingGrowthState <= growthState
       and growthState <= ft.maxPreparingGrowthState then
        stateText = g_i18n:getText("ui_growthMapReadyToPrepareForHarvest")
    elseif minHarvest <= growthState and growthState <= maxHarvest then
        stateText = g_i18n:getText("ui_growthMapReadyToHarvest")
    end
    
    return cropName, stateText, iconFile
end

-- ========================================
-- SORTING FUNCTIONS
-- ========================================

function FieldManager:applySorting()
    table.sort(self.farmlands, function(a, b)
        if a.sectionOrder ~= b.sectionOrder then
            return a.sectionOrder < b.sectionOrder
        end

        local function cmpString(x, y)
            if x == y then return 0 end
            if x == nil then return 1 end
            if y == nil then return -1 end
            return (x < y) and -1 or 1
        end

        if self.sortColumn == "number" then
            local an = tonumber(a.farmland.name)
            local bn = tonumber(b.farmland.name)
            if an and bn then
                if an == bn then return false end
                return (an < bn) == self.sortAscending
            else
                return (a.farmland.name < b.farmland.name) == self.sortAscending
            end
        elseif self.sortColumn == "farmlandArea" then
            if a.farmlandArea == b.farmlandArea then
                return (a.farmland.name < b.farmland.name) == self.sortAscending
            end
            return (a.farmlandArea < b.farmlandArea) == self.sortAscending
        elseif self.sortColumn == "fieldArea" then
            local va = a.fieldArea or -1
            local vb = b.fieldArea or -1
            if va == vb then
                return (a.farmland.name < b.farmland.name) == self.sortAscending
            end
            return (va < vb) == self.sortAscending
        elseif self.sortColumn == "crop" then
            local c = cmpString(a.cropName, b.cropName)
            if c == 0 then
                return (a.farmland.name < b.farmland.name) == self.sortAscending
            end
            return (c < 0) == self.sortAscending
        else
            local an = tonumber(a.farmland.name)
            local bn = tonumber(b.farmland.name)
            if an and bn then return an < bn
            else return a.farmland.name < b.farmland.name end
        end
    end)
end

function FieldManager:applyLeaseSorting()
    table.sort(self.leaseFields, function(a, b)
        if a.sectionOrder ~= b.sectionOrder then
            return a.sectionOrder < b.sectionOrder
        end

        local function cmpString(x, y)
            if x == y then return 0 end
            if x == nil then return 1 end
            if y == nil then return -1 end
            return (x < y) and -1 or 1
        end

        if self.leaseSortColumn == "number" then
            local an = tonumber(a.farmland.name)
            local bn = tonumber(b.farmland.name)
            if an and bn then
                if an == bn then return false end
                return (an < bn) == self.leaseSortAscending
            else
                return (a.farmland.name < b.farmland.name) == self.leaseSortAscending
            end
        elseif self.leaseSortColumn == "owner" then
            local c = cmpString(a.farmName, b.farmName)
            if c == 0 then
                local an = tonumber(a.farmland.name)
                local bn = tonumber(b.farmland.name)
                if an and bn then return an < bn
                else return a.farmland.name < b.farmland.name end
            end
            return (c < 0) == self.leaseSortAscending
        elseif self.leaseSortColumn == "farmlandArea" then
            if a.farmlandArea == b.farmlandArea then
                return (a.farmland.name < b.farmland.name) == self.leaseSortAscending
            end
            return (a.farmlandArea < b.farmlandArea) == self.leaseSortAscending
        elseif self.leaseSortColumn == "fieldArea" then
            local va = a.fieldArea or -1
            local vb = b.fieldArea or -1
            if va == vb then
                return (a.farmland.name < b.farmland.name) == self.leaseSortAscending
            end
            return (va < vb) == self.leaseSortAscending
        elseif self.leaseSortColumn == "crop" then
            local c = cmpString(a.cropName, b.cropName)
            if c == 0 then
                return (a.farmland.name < b.farmland.name) == self.leaseSortAscending
            end
            return (c < 0) == self.leaseSortAscending
        else
            local an = tonumber(a.farmland.name)
            local bn = tonumber(b.farmland.name)
            if an and bn then return an < bn
            else return a.farmland.name < b.farmland.name end
        end
    end)
end

function FieldManager:sortFieldsBy(column)
    if self.sortColumn == column then
        self.sortAscending = not self.sortAscending
    else
        self.sortColumn = column
        -- Default ascending for number and crop, descending for areas
        if column == "farmlandArea" or column == "fieldArea" then
            self.sortAscending = false
        else
            self.sortAscending = true
        end
    end
    self:applySorting()
end

function FieldManager:sortLeaseFieldsBy(column)
    if self.leaseSortColumn == column then
        self.leaseSortAscending = not self.leaseSortAscending
    else
        self.leaseSortColumn = column
        -- Default ascending for number, owner and crop, descending for areas
        if column == "farmlandArea" or column == "fieldArea" then
            self.leaseSortAscending = false
        else
            self.leaseSortAscending = true
        end
    end
    self:applyLeaseSorting()
end

-- ========================================
-- STATISTICS FUNCTIONS
-- ========================================

function FieldManager:getFieldStatistics()
    local yourFields = 0
    local yourArea = 0
    local totalFields = #self.farmlands
    local totalArea = 0
    local currentFarmId = g_currentMission:getFarmId()
    
    for _, entry in ipairs(self.farmlands) do
        totalArea = totalArea + entry.farmlandArea
        if entry.farmland.farmId == currentFarmId then
            yourFields = yourFields + 1
            yourArea = yourArea + entry.farmlandArea
        end
    end
    
    return {
        yourFields = yourFields,
        yourArea = yourArea,
        totalFields = totalFields,
        totalArea = totalArea
    }
end

function FieldManager:getLeaseStatistics()
    local npcCount = 0
    local npcArea = 0
    local otherCount = 0
    local otherArea = 0

    for _, entry in ipairs(self.leaseFields) do
        if entry.sectionOrder == "1" then
            npcCount = npcCount + 1
            npcArea = npcArea + entry.farmlandArea
        else
            otherCount = otherCount + 1
            otherArea = otherArea + entry.farmlandArea
        end
    end

    local totalAvailable = #self.leaseFields
    local totalArea = npcArea + otherArea

    return {
        availableCount = totalAvailable,
        availableArea = totalArea,
        npcCount = npcCount,
        npcArea = npcArea
    }
end


function FieldManager:getPlayerFields()
    return self.farmlands
end

function FieldManager:getLeaseFields()
    return self.leaseFields
end

function FieldManager:getRentedFields()
    return self.rentedFields
end

if FieldManager.debug then
    print("--- FieldManager loaded")
end