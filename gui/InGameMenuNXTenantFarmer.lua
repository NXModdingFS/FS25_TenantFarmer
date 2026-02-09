InGameMenuCombined = {}
InGameMenuCombined._mt = Class(InGameMenuCombined, TabbedMenuFrameElement)
InGameMenuCombined.debug = true

-- Categories for the two pages
InGameMenuCombined.CATEGORIES = {
    FIELD_OVERVIEW = 1,
    RENTED_FIELDS = 2
}

InGameMenuCombined.CATEGORY_TEXTS = {
    "ui_tab_fields",
    "ui_tab_rented_fields"
}

InGameMenuCombined.NUM_CATEGORIES = #InGameMenuCombined.CATEGORY_TEXTS

function InGameMenuCombined.new(i18n, messageCenter)
    local self = InGameMenuCombined:superClass().new(nil, InGameMenuCombined._mt)

    self.name = "InGameMenuCombined"
    self.i18n = i18n
    self.messageCenter = messageCenter
    
    -- Field data
    self.farmlands = {}
    self.sortColumn = "number"
    self.sortAscending = true
    
    -- Rented fields data (placeholder for future implementation)
    self.rentedFields = {}
    
    self.lastUpdateTime = 0
    self.autoRefreshInterval = 5000
    
    -- Page management
    self.subCategoryPages = {}
    self.subCategoryTabs = {}

    self.backButtonInfo = {
        inputAction = InputAction.MENU_BACK
    }
    
    self.refreshButtonInfo = {
        text = string.upper(self.i18n:getText("ui_refresh")),
        inputAction = InputAction.MENU_EXTRA_1,
        callback = function()
            self:updateContent()
        end
    }

    self:setMenuButtonInfo({
        self.backButtonInfo,
        self.refreshButtonInfo
    })

    if InGameMenuCombined.debug then
        print("--- InGameMenuCombined initialized")
    end

    return self
end

function InGameMenuCombined:delete()
    InGameMenuCombined:superClass().delete(self)
end

function InGameMenuCombined:copyAttributes(src)
    InGameMenuCombined:superClass().copyAttributes(self, src)
    self.i18n = src.i18n
end

function InGameMenuCombined:onGuiSetupFinished()
    InGameMenuCombined:superClass().onGuiSetupFinished(self)
    
    if InGameMenuCombined.debug then
        print("--- InGameMenuCombined:onGuiSetupFinished")
        print("--- fieldTable exists:", self.fieldTable ~= nil)
        print("--- rentedFieldsTable exists:", self.rentedFieldsTable ~= nil)
    end
    
    -- Setup both tables
    if self.fieldTable then
        self.fieldTable:setDataSource(self)
        self.fieldTable:setDelegate(self)
    else
        print("ERROR: fieldTable not found!")
    end
    
    if self.rentedFieldsTable then
        self.rentedFieldsTable:setDataSource(self)
        self.rentedFieldsTable:setDelegate(self)
    else
        print("ERROR: rentedFieldsTable not found!")
    end
end

function InGameMenuCombined:initialize()
    if InGameMenuCombined.debug then
        print("--- InGameMenuCombined:initialize")
    end
    
    -- Setup tab navigation
    self.subCategoryTabs[self.CATEGORIES.FIELD_OVERVIEW] = self.fieldOverviewTab
    self.subCategoryTabs[self.CATEGORIES.RENTED_FIELDS] = self.rentedFieldsTab

    self.subCategoryPages[self.CATEGORIES.FIELD_OVERVIEW] = self.fieldOverviewPage
    self.subCategoryPages[self.CATEGORIES.RENTED_FIELDS] = self.rentedFieldsPage

    for key = 1, InGameMenuCombined.NUM_CATEGORIES do
        self.subCategoryPaging:addText(tostring(key))

        self.subCategoryTabs[key]:getDescendantByName("background"):setSize(
            self.subCategoryTabs[key].size[1], 
            self.subCategoryTabs[key].size[2]
        )
        
        self.subCategoryTabs[key].onClickCallback = function ()
            self:updateSubCategoryPages(key)
        end
    end
    
    self.subCategoryPaging:setSize(self.subCategoryBox.maxFlowSize + 140 * g_pixelSizeScaledX)
end

function InGameMenuCombined:onFrameOpen()
    InGameMenuCombined:superClass().onFrameOpen(self)
    
    if InGameMenuCombined.debug then
        print("--- InGameMenuCombined:onFrameOpen")
    end
    
    self.lastUpdateTime = 0
    self:updateContent()
    self:updateBalance()
    
    -- Start on Field Overview page
    self:updateSubCategoryPages(self.CATEGORIES.FIELD_OVERVIEW)
    FocusManager:setFocus(self.subCategoryPages[self.CATEGORIES.FIELD_OVERVIEW]:getDescendantByName("layout"))
end

function InGameMenuCombined:onFrameClose()
    InGameMenuCombined:superClass().onFrameClose(self)
    self.farmlands = {}
    self.rentedFields = {}
end

function InGameMenuCombined:update(dt)
    InGameMenuCombined:superClass().update(self, dt)
    
    self.lastUpdateTime = self.lastUpdateTime + dt
    
    if self.lastUpdateTime >= self.autoRefreshInterval then
        self.lastUpdateTime = 0
        self:updateContent()
        self:updateBalance()
    end
end

function InGameMenuCombined:updateSubCategoryPages(state)
    for i, _ in ipairs(self.subCategoryPages) do
        self.subCategoryPages[i]:setVisible(false)
        self.subCategoryTabs[i]:setSelected(false)
    end
    
    self.subCategoryPages[state]:setVisible(true)
    self.subCategoryTabs[state]:setSelected(true)
    self.subCategoryPaging.state = state
    
    -- Reload appropriate table
    if state == self.CATEGORIES.FIELD_OVERVIEW then
        if self.fieldTable then
            self.fieldTable:reloadData()
        end
        self:updateFieldFooter()
    elseif state == self.CATEGORIES.RENTED_FIELDS then
        if self.rentedFieldsTable then
            self.rentedFieldsTable:reloadData()
        end
        -- No footer update needed for rented fields placeholder
    end
end

function InGameMenuCombined:updateContent()
    if InGameMenuCombined.debug then
        print("--- InGameMenuCombined:updateContent")
    end
    
    -- Update field data
    self:updateFieldData()
    
    -- Update rented fields data (placeholder - currently empty)
    self:updateRentedFieldsData()
    
    if self.fieldTable then
        self.fieldTable:reloadData()
    end
    
    if self.rentedFieldsTable then
        self.rentedFieldsTable:reloadData()
    end
    
    self:updateBalance()
end

-- ========================================
-- FIELD OVERVIEW PAGE FUNCTIONS
-- ========================================

function InGameMenuCombined:updateFieldData()
    self.farmlands = {}
    
    if not g_farmlandManager or not g_farmlandManager.farmlands then
        return
    end
    
    for _, farmland in pairs(g_farmlandManager.farmlands) do
        -- Get current player's farm ID
        local playerFarmId = g_currentMission:getFarmId()
        
        -- Only show farmlands owned by the player
        if farmland.showOnFarmlandsScreen and farmland.farmId == playerFarmId and playerFarmId ~= FarmManager.SPECTATOR_FARM_ID then
            local farmName, farmColor, sectionName, sectionOrder = self:getFarmNameAndColor(farmland)
            local entry = {
                farmName = farmName, 
                farmColor = farmColor, 
                farmland = farmland, 
                sectionName = sectionName, 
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
                entry.cropName = "--"
            end
            
            table.insert(self.farmlands, entry)
        end
    end
    
    self:applySorting()
end

function InGameMenuCombined:applySorting()
    table.sort(self.farmlands, function(a, b)
        if a.sectionOrder ~= b.sectionOrder then
            return a.sectionOrder < b.sectionOrder
        end

        local asc = self.sortAscending and 1 or -1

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
            if an and bn then
                return an < bn
            else
                return a.farmland.name < b.farmland.name
            end
        end
    end)
end

function InGameMenuCombined:getFarmNameAndColor(thisFarmland)
    local ownerFarmId = thisFarmland.farmId
    local farmColor = { 1, 1, 1, 1 }
    local farmName = ""
    local sectionName = ""
    local sectionOrder = "9"

    if ownerFarmId == g_currentMission:getFarmId() and ownerFarmId ~= FarmManager.SPECTATOR_FARM_ID then
        farmName = g_i18n:getText("ownerYou")
        if g_currentMission.missionDynamicInfo.isMultiplayer then
            local farm = g_farmManager:getFarmById(ownerFarmId)
            if farm ~= nil then
                farmName = farm.name .. string.format(" (%s)", g_i18n:getText("ownerYou"))
                farmColor = Farm.COLORS[farm.color]
            end
        end
        sectionName = farmName
        sectionOrder = "1"
    elseif ownerFarmId == AccessHandler.EVERYONE or ownerFarmId == AccessHandler.NOBODY then
        farmColor = { 0.5, 0.5, 0.5, 1 }
        local npc = thisFarmland:getNPC()
        if npc ~= nil then
            farmName = "NPC-" .. npc.title
            sectionName = "NPC"
            sectionOrder = "7"
        else
            farmName = g_i18n:getText("ownerUnknown")
            sectionName = farmName
            sectionOrder = "8"
        end
    else
        local farm = g_farmManager:getFarmById(ownerFarmId)
        if farm ~= nil then
            farmName = farm.name
            farmColor = Farm.COLORS[farm.color]
            sectionName = farmName
            sectionOrder = "2-" .. sectionName
        else
            farmName = g_i18n:getText("ownerUnknown")
            farmColor = { 0.5, 0.5, 0.5, 1 }
            sectionName = farmName
            sectionOrder = "9"
        end
    end
    
    return farmName, farmColor, sectionName, sectionOrder
end

function InGameMenuCombined:updateFieldFooter()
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
    
    if self.yourFieldsCount then
        self.yourFieldsCount:setText(string.format("%d", yourFields))
    end
    
    if self.yourTotalArea then
        self.yourTotalArea:setText(string.format("%.2f %s", g_i18n:getArea(yourArea), g_i18n:getAreaUnit()))
    end
    
    if self.totalFieldsCount then
        self.totalFieldsCount:setText(string.format("%d", totalFields))
    end
    
    if self.totalArea then
        self.totalArea:setText(string.format("%.2f %s", g_i18n:getArea(totalArea), g_i18n:getAreaUnit()))
    end
end

-- Field sorting functions
function InGameMenuCombined:onClickSortByNumber()
    if self.sortColumn == "number" then
        self.sortAscending = not self.sortAscending
    else
        self.sortColumn = "number"
        self.sortAscending = true
    end
    self:applySorting()
    if self.fieldTable then
        self.fieldTable:reloadData()
    end
end

function InGameMenuCombined:onClickSortByFarmlandArea()
    if self.sortColumn == "farmlandArea" then
        self.sortAscending = not self.sortAscending
    else
        self.sortColumn = "farmlandArea"
        self.sortAscending = false
    end
    self:applySorting()
    if self.fieldTable then
        self.fieldTable:reloadData()
    end
end

function InGameMenuCombined:onClickSortByFieldArea()
    if self.sortColumn == "fieldArea" then
        self.sortAscending = not self.sortAscending
    else
        self.sortColumn = "fieldArea"
        self.sortAscending = false
    end
    self:applySorting()
    if self.fieldTable then
        self.fieldTable:reloadData()
    end
end

function InGameMenuCombined:onClickSortByCrop()
    if self.sortColumn == "crop" then
        self.sortAscending = not self.sortAscending
    else
        self.sortColumn = "crop"
        self.sortAscending = true
    end
    self:applySorting()
    if self.fieldTable then
        self.fieldTable:reloadData()
    end
end

-- ========================================
-- RENTED FIELDS PAGE FUNCTIONS (PLACEHOLDER)
-- ========================================

function InGameMenuCombined:updateRentedFieldsData()
    -- Placeholder function for future rented fields implementation
    -- Currently keeps the table empty
    self.rentedFields = {}
    
    if InGameMenuCombined.debug then
        print("--- updateRentedFieldsData called (placeholder - no data)")
    end
end

-- ========================================
-- TABLE DATA SOURCE FUNCTIONS
-- ========================================

function InGameMenuCombined:updateBalance()
    if self.currentBalanceText and g_currentMission then
        local farmId = g_currentMission:getFarmId()
        local balance = g_currentMission:getMoney(farmId)
        self.currentBalanceText:setText(g_i18n:formatMoney(balance, 0, true, true))
    end
end

function InGameMenuCombined:getNumberOfSections()
    return 1
end

function InGameMenuCombined:getNumberOfItemsInSection(list, section)
    if list == self.fieldTable then
        return #self.farmlands
    elseif list == self.rentedFieldsTable then
        return #self.rentedFields
    end
    return 0
end

function InGameMenuCombined:populateCellForItemInSection(list, section, index, cell)
    if list == self.fieldTable then
        self:populateFieldCell(cell, index)
    elseif list == self.rentedFieldsTable then
        self:populateRentedFieldCell(cell, index)
    end
end

function InGameMenuCombined:populateFieldCell(cell, index)
    local entry = self.farmlands[index]
    if not entry then return end
    
    local thisFarmland = entry.farmland
    
    local function safeSetText(attrName, text)
        local attr = cell:getAttribute(attrName)
        if attr and attr.setText then
            attr:setText(text)
        end
    end
    
    local function safeSetColor(attrName, color)
        local attr = cell:getAttribute(attrName)
        if attr then
            attr.textColor = color
        end
    end
    
    local function safeSetVisible(attrName, visible)
        local attr = cell:getAttribute(attrName)
        if attr and attr.setVisible then
            attr:setVisible(visible)
        end
    end
    
    -- Farmland name
    safeSetText("farmlandName", thisFarmland.name)
    
    -- Owner
    safeSetText("farmlandOwner", entry.farmName)
    safeSetColor("farmlandOwner", entry.farmColor)
    
    -- Farmland area
    safeSetText("farmlandAreaHa", string.format("%.2f %s", g_i18n:getArea(entry.farmlandArea), g_i18n:getAreaUnit()))
    
    -- Field area
    if entry.fieldArea ~= nil then
        safeSetText("fieldAreaHa", string.format("%.2f %s", g_i18n:getArea(entry.fieldArea), g_i18n:getAreaUnit()))
    else
        safeSetText("fieldAreaHa", "--")
    end
    
    -- Crop and state
    if thisFarmland.field ~= nil then
        local field = thisFarmland.field
        local fruitNamePos = "--"
        local fruitStatePos = "--"
        
        local x, z = field:getCenterOfFieldWorldPosition()
        local fruitTypeIndexPos, growthState = FSDensityMapUtil.getFruitTypeIndexAtWorldPos(x, z)
        
        if fruitTypeIndexPos ~= nil then
            local fruitTypePos = g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndexPos)
            fruitNamePos = fruitTypePos.fillType.title
            
            local attr = cell:getAttribute("ftIcon")
            if attr then
                attr:setImageFilename(fruitTypePos.fillType.hudOverlayFilename)
                attr:setVisible(true)
            end
            
            -- Growth state
            local minHarvest = fruitTypePos.minHarvestingGrowthState
            local maxHarvest = fruitTypePos.maxHarvestingGrowthState
            local maxGrowing = fruitTypePos.minHarvestingGrowthState - 1
            local withered = fruitTypePos.maxHarvestingGrowthState + 1
            
            if fruitTypePos.minPreparingGrowthState >= 0 then
                maxGrowing = math.min(maxGrowing, fruitTypePos.minPreparingGrowthState - 1)
            end
            
            if fruitTypePos.maxPreparingGrowthState >= 0 then
                withered = fruitTypePos.maxPreparingGrowthState + 1
            end
            
            if growthState == fruitTypePos.cutState then
                fruitStatePos = g_i18n:getText("ui_growthMapCut")
            elseif growthState == withered then
                fruitStatePos = g_i18n:getText("ui_growthMapWithered")
            elseif growthState > 0 and growthState <= maxGrowing then
                fruitStatePos = g_i18n:getText("ui_growthMapGrowing") .. " (" .. tostring(growthState) .. " / " .. tostring(maxHarvest) .. ")"
            elseif fruitTypePos.minPreparingGrowthState >= 0 and fruitTypePos.minPreparingGrowthState <= growthState and growthState <= fruitTypePos.maxPreparingGrowthState then
                fruitStatePos = g_i18n:getText("ui_growthMapReadyToPrepareForHarvest")
            elseif minHarvest <= growthState and growthState <= maxHarvest then
                fruitStatePos = g_i18n:getText("ui_growthMapReadyToHarvest")
            end
        else
            safeSetVisible("ftIcon", false)
        end
        
        safeSetText("fieldCrop", entry.cropName)
        safeSetText("fieldCropState", fruitStatePos)
    else
        safeSetText("fieldCrop", "--")
        safeSetText("fieldCropState", "--")
        safeSetVisible("ftIcon", false)
    end
end

function InGameMenuCombined:populateRentedFieldCell(cell, index)
    -- Placeholder function for rented fields
    -- This will be implemented when the rented fields system is added
    local function safeSetText(attrName, text)
        local attr = cell:getAttribute(attrName)
        if attr and attr.setText then
            attr:setText(text)
        end
    end
    
    -- Set all cells to placeholder values
    safeSetText("rentedFieldName", "--")
    safeSetText("rentedLandlord", "--")
    safeSetText("rentedFarmlandArea", "--")
    safeSetText("rentedFieldArea", "--")
    safeSetText("rentedRentCost", "--")
    safeSetText("rentedRentPeriod", "--")
    safeSetText("rentedRentRemaining", "--")
    safeSetText("rentedActions", "--")
end

function InGameMenuCombined:onListSelectionChanged(list, section, index)
    -- Keep track of selected items
    if list == self.fieldTable then
        self.selectedFieldIndex = index
    elseif list == self.rentedFieldsTable then
        self.selectedRentedFieldIndex = index
    end
end