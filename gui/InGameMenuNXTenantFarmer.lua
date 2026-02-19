InGameMenuCombined = {}
InGameMenuCombined._mt = Class(InGameMenuCombined, TabbedMenuFrameElement)
InGameMenuCombined.debug = true

-- Categories for the three pages
InGameMenuCombined.CATEGORIES = {
    FIELD_OVERVIEW  = 1,
    RENTED_FIELDS   = 2,
    LEASE_MANAGER   = 3
}

InGameMenuCombined.CATEGORY_TEXTS = {
    "ui_tab_fields",
    "ui_tab_rented_fields",
    "ui_tab_lease_manager"
}

InGameMenuCombined.NUM_CATEGORIES = #InGameMenuCombined.CATEGORY_TEXTS

function InGameMenuCombined.new(i18n, messageCenter)
    local self = InGameMenuCombined:superClass().new(nil, InGameMenuCombined._mt)

    self.name = "InGameMenuCombined"
    self.i18n = i18n
    self.messageCenter = messageCenter
    
    -- Create FieldManager instance to handle all data logic
    self.fieldManager = FieldManager:new()
    
    self.lastUpdateTime = 0
    self.autoRefreshInterval = 5000
    
    -- Page management
    self.subCategoryPages = {}
    self.subCategoryTabs  = {}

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
    
    self.leaseButtonInfo = {
        text = string.upper(self.i18n:getText("ui_lease_field")),
        inputAction = InputAction.MENU_ACCEPT,
        disabled = true,  -- Initially disabled, enabled only on Lease Manager page
        callback = function()
            self:onLeaseFieldClicked()
        end
    }
    
    self.terminateLeaseButtonInfo = {
        text = string.upper(g_i18n:getText("ui_terminate_lease") or "TERMINATE LEASE"),
        inputAction = InputAction.MENU_ACTIVATE,
        disabled = true,  -- Initially disabled, enabled only on Tenant Manager page with selection
        callback = function()
            self:onTerminateLeaseClicked()
        end
    }

    self:setMenuButtonInfo({
        self.backButtonInfo,
        self.refreshButtonInfo,
        self.leaseButtonInfo,
        self.terminateLeaseButtonInfo,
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
        print("--- fieldTable exists:",       self.fieldTable ~= nil)
        print("--- rentedFieldsTable exists:", self.rentedFieldsTable ~= nil)
        print("--- leaseFieldsTable exists:",  self.leaseFieldsTable ~= nil)
        print("--- rentedOutFieldsTable exists:", self.rentedOutFieldsTable ~= nil)
    end
    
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

    if self.leaseFieldsTable then
        self.leaseFieldsTable:setDataSource(self)
        self.leaseFieldsTable:setDelegate(self)
    else
        print("ERROR: leaseFieldsTable not found!")
    end

    if self.rentedOutFieldsTable then
        self.rentedOutFieldsTable:setDataSource(self)
        self.rentedOutFieldsTable:setDelegate(self)
    else
        print("ERROR: rentedOutFieldsTable not found!")
    end
end

function InGameMenuCombined:initialize()
    if InGameMenuCombined.debug then
        print("--- InGameMenuCombined:initialize")
    end
    
    -- Setup tab navigation
    self.subCategoryTabs[self.CATEGORIES.FIELD_OVERVIEW]  = self.fieldOverviewTab
    self.subCategoryTabs[self.CATEGORIES.RENTED_FIELDS]   = self.rentedFieldsTab
    self.subCategoryTabs[self.CATEGORIES.LEASE_MANAGER]   = self.leaseManagerTab

    self.subCategoryPages[self.CATEGORIES.FIELD_OVERVIEW] = self.fieldOverviewPage
    self.subCategoryPages[self.CATEGORIES.RENTED_FIELDS]  = self.rentedFieldsPage
    self.subCategoryPages[self.CATEGORIES.LEASE_MANAGER]  = self.leaseManagerPage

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
    -- FieldManager handles data cleanup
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
    
    -- Rebuild the visible button set for each page.
    -- self.rentFieldButtonInfo and self.terminateTenancyButtonInfo are injected
    -- by RentManager.lua's wrapper of InGameMenuCombined.new().
    if state == self.CATEGORIES.FIELD_OVERVIEW then
        -- Owned Fields: Back + Refresh + Rent Field
        if self.rentFieldButtonInfo then
            self.rentFieldButtonInfo.disabled = (self.selectedFieldIndex == nil)
        end
        self:setMenuButtonInfo({
            self.backButtonInfo,
            self.refreshButtonInfo,
            self.rentFieldButtonInfo,  -- nil entries are ignored by the engine
        })

    elseif state == self.CATEGORIES.RENTED_FIELDS then
        -- Leased / Rented-out Fields: Back + Refresh + Terminate Lease + Terminate Tenancy
        self.terminateLeaseButtonInfo.disabled = (self.selectedRentedFieldIndex == nil)
        if self.terminateTenancyButtonInfo then
            self.terminateTenancyButtonInfo.disabled = (self.selectedRentedOutFieldIndex == nil)
        end
        self:setMenuButtonInfo({
            self.backButtonInfo,
            self.refreshButtonInfo,
            self.terminateLeaseButtonInfo,
            self.terminateTenancyButtonInfo,
        })

    elseif state == self.CATEGORIES.LEASE_MANAGER then
        -- Lease Manager: Back + Refresh + Lease Field
        self.leaseButtonInfo.disabled = false
        self:setMenuButtonInfo({
            self.backButtonInfo,
            self.refreshButtonInfo,
            self.leaseButtonInfo,
        })

    else
        self:setMenuButtonInfo({
            self.backButtonInfo,
            self.refreshButtonInfo,
        })
    end

    self:setMenuButtonInfoDirty()
    
    -- Reload appropriate table / footer
    if state == self.CATEGORIES.FIELD_OVERVIEW then
        if self.fieldTable then self.fieldTable:reloadData() end
        self:updateFieldFooter()
    elseif state == self.CATEGORIES.RENTED_FIELDS then
        if self.rentedFieldsTable then self.rentedFieldsTable:reloadData() end
        if self.rentedOutFieldsTable then self.rentedOutFieldsTable:reloadData() end
        self:updateTenantFooter()
    elseif state == self.CATEGORIES.LEASE_MANAGER then
        if self.leaseFieldsTable then self.leaseFieldsTable:reloadData() end
        self:updateLeaseFooter()
    end
end

function InGameMenuCombined:updateContent()
    if InGameMenuCombined.debug then
        print("--- InGameMenuCombined:updateContent")
    end
    
    -- Use FieldManager to fetch data
    self:updateFieldData()
    self:updateRentedFieldsData()
    self:updateLeaseFieldData()
    
    if self.fieldTable       then self.fieldTable:reloadData()       end
    if self.rentedFieldsTable then self.rentedFieldsTable:reloadData() end
    if self.leaseFieldsTable  then self.leaseFieldsTable:reloadData()  end
    if self.rentedOutFieldsTable then self.rentedOutFieldsTable:reloadData() end
    
    self:updateBalance()
end

-- ========================================
-- DATA UPDATE FUNCTIONS (using FieldManager)
-- ========================================

function InGameMenuCombined:updateFieldData()
    self.fieldManager:fetchPlayerFields()
end

function InGameMenuCombined:updateRentedFieldsData()
    self.fieldManager:fetchRentedFields()
end

function InGameMenuCombined:updateLeaseFieldData()
    self.fieldManager:fetchLeaseFields()
end

-- ========================================
-- FOOTER UPDATE FUNCTIONS (using FieldManager)
-- ========================================

function InGameMenuCombined:updateFieldFooter()
    local stats = self.fieldManager:getFieldStatistics()
    
    if self.yourFieldsCount then
        self.yourFieldsCount:setText(string.format("%d", stats.yourFields))
    end
    if self.yourTotalArea then
        self.yourTotalArea:setText(string.format("%.2f %s", g_i18n:getArea(stats.yourArea), g_i18n:getAreaUnit()))
    end

    -- Rented-out stats in the footer
    local rentedOutCount  = 0
    local monthlyIncome   = 0
    if g_rentManager then
        for farmlandId, agreement in pairs(g_rentManager.fieldRentAgreements) do
            if agreement.farmId == g_currentMission:getFarmId() then
                rentedOutCount = rentedOutCount + 1
                monthlyIncome  = monthlyIncome + agreement.price
            end
        end
    end
    if self.rentedOutCount then
        self.rentedOutCount:setText(string.format("%d", rentedOutCount))
    end
    if self.totalRentalIncome then
        self.totalRentalIncome:setText(g_i18n:formatMoney(monthlyIncome, 0, true, true) .. "/mo")
    end
end

function InGameMenuCombined:updateLeaseFooter()
    local stats = self.fieldManager:getLeaseStatistics()
    
    if self.leaseAvailableCount then
        self.leaseAvailableCount:setText(string.format("%d", stats.availableCount))
    end
    if self.leaseAvailableArea then
        self.leaseAvailableArea:setText(string.format("%.2f %s", g_i18n:getArea(stats.availableArea), g_i18n:getAreaUnit()))
    end
    if self.leaseNpcCount then
        self.leaseNpcCount:setText(string.format("%d", stats.npcCount))
    end
    if self.leaseNpcArea then
        self.leaseNpcArea:setText(string.format("%.2f %s", g_i18n:getArea(stats.npcArea), g_i18n:getAreaUnit()))
    end
end

function InGameMenuCombined:updateTenantFooter()
    -- Section 1: fields leased FROM NPCs (you are the tenant, you pay)
    if NXTenantFarmer.tenantManager then
        local tenantFields = self.fieldManager:getRentedFields()
        local stats = NXTenantFarmer.tenantManager:getTenantStatistics(tenantFields)
        
        if self.tenantFieldsCount then
            self.tenantFieldsCount:setText(string.format("%d", stats.totalFields))
        end
        if self.tenantTotalArea then
            self.tenantTotalArea:setText(string.format("%.2f %s", g_i18n:getArea(stats.totalArea), g_i18n:getAreaUnit()))
        end
        if self.tenantMonthlyRent then
            self.tenantMonthlyRent:setText(g_i18n:formatMoney(stats.totalMonthlyRent, 0, true, true) .. "/mo")
        end
        if self.tenantTotalPaid then
            self.tenantTotalPaid:setText(g_i18n:formatMoney(stats.totalPaid, 0, true, true))
        end
    end

    -- Section 2: fields rented OUT to NPCs (NPC is the tenant, you receive income)
    local rentedOutFields = {}
    if g_rentManager then
        local playerFarmId = g_currentMission:getFarmId()
        for farmlandId, agreement in pairs(g_rentManager.fieldRentAgreements) do
            if agreement.farmId == playerFarmId then
                local farmland = g_farmlandManager:getFarmlandById(farmlandId)
                if farmland then
                    table.insert(rentedOutFields, { farmland = farmland, agreement = agreement })
                end
            end
        end
    end

    local roCount       = #rentedOutFields
    local roArea        = 0
    local roMonthly     = 0
    local roTotalEarned = 0
    for _, e in ipairs(rentedOutFields) do
        roArea        = roArea + e.farmland.areaInHa
        roMonthly     = roMonthly + e.agreement.price
        -- Total earned = price * (duration + 1) same logic as TenantManager:getTotalPaid
        roTotalEarned = roTotalEarned + e.agreement.price * (e.agreement.duration + 1)
    end

    if self.rentedOutCount then
        self.rentedOutCount:setText(string.format("%d", roCount))
    end
    if self.rentedOutTotalArea then
        self.rentedOutTotalArea:setText(string.format("%.2f %s", g_i18n:getArea(roArea), g_i18n:getAreaUnit()))
    end
    if self.totalRentalIncome then
        self.totalRentalIncome:setText(g_i18n:formatMoney(roMonthly, 0, true, true) .. "/mo")
    end
    if self.totalRentalEarned then
        self.totalRentalEarned:setText(g_i18n:formatMoney(roTotalEarned, 0, true, true))
    end
end

-- ========================================
-- LEASE FIELD BUTTON HANDLER
-- ========================================

function InGameMenuCombined:onLeaseFieldClicked()
    if InGameMenuCombined.debug then
        print("--- InGameMenuCombined:onLeaseFieldClicked")
    end
    
    -- Check if we're on the Lease Manager page
    if self.subCategoryPaging.state ~= self.CATEGORIES.LEASE_MANAGER then
        if InGameMenuCombined.debug then
            print("--- Lease button clicked but not on Lease Manager page")
        end
        return
    end
    
    -- Get the selected field index
    local index = self.selectedLeaseFieldIndex
    if not index or index == 0 then
        if InGameMenuCombined.debug then
            print("--- No field selected for leasing")
        end
        InfoDialog.show(g_i18n:getText("ui_lease_no_selection"))
        return
    end
    
    -- Get the field data
    local entry = self.fieldManager:getLeaseFields()[index]
    if not entry or not entry.farmland or not entry.farmland.id then
        if InGameMenuCombined.debug then
            print("--- Invalid field entry for leasing")
        end
        return
    end
    
    local farmlandId = entry.farmland.id
    
    -- Check if already leased
    if NXTenantFarmer.leaseManager:isFarmlandLeased(farmlandId) then
        InfoDialog.show(g_i18n:getText("ui_lease_already_leased"))
        return
    end
    
    -- Calculate lease price
    local monthlyPrice = NXTenantFarmer.leaseManager:calculateLeasePrice(farmlandId)
    
    -- Get player's farm ID
    local farmId = g_currentMission:getFarmId()
    
    -- Check if player has enough money for first month
    local balance = g_currentMission:getMoney(farmId)
    if balance < monthlyPrice then
        InfoDialog.show(g_i18n:getText("ui_lease_insufficient_funds"))
        return
    end
    
    -- Show confirmation dialog
    local text = string.format(
        g_i18n:getText("ui_lease_confirm_text"),
        entry.farmland.name or tostring(farmlandId),
        g_i18n:formatMoney(monthlyPrice, 0, true, true)
    )
    local title = g_i18n:getText("ui_lease_confirm_title")
    
    YesNoDialog.show(
        self.onYesNoLeaseFarmland,
        self,
        text,
        title
    )
end

function InGameMenuCombined:onYesNoLeaseFarmland(accepted)
    if not accepted then
        return
    end
    
    local index = self.selectedLeaseFieldIndex
    local entry = self.fieldManager:getLeaseFields()[index]
    
    if not entry or not entry.farmland or not entry.farmland.id then
        return
    end
    
    local farmlandId = entry.farmland.id
    local farmId = g_currentMission:getFarmId()
    local monthlyPrice = NXTenantFarmer.leaseManager:calculateLeasePrice(farmlandId)
    
    if InGameMenuCombined.debug then
        print(string.format("--- Confirming lease for farmland %d at %s/mo", farmlandId, monthlyPrice))
    end
    
    -- Create the lease
    local success = NXTenantFarmer.leaseManager:createLease(farmlandId, farmId, monthlyPrice)
    
    if success then
        -- ✅ FIX: Charge the first month immediately using the correct MoneyType
        g_currentMission:addMoney(
            -monthlyPrice,
            farmId,
            MoneyType.FIELD_LEASE,  -- ✅ FIXED: Was MoneyType.PURCHASE_FARMLAND
            true,   -- showNotification
            true    -- updateFinanceStats
        )
        
        if InGameMenuCombined.debug then
            print(string.format("✅ First month payment charged: %s using MoneyType.FIELD_LEASE", g_i18n:formatMoney(monthlyPrice, 0, true, true)))
        end
        
        -- Show success message
        local successText = string.format(
            g_i18n:getText("ui_lease_success"),
            entry.farmland.name or tostring(farmlandId),
            g_i18n:formatMoney(monthlyPrice, 0, true, true)
        )
        InfoDialog.show(successText)
        
        -- Refresh the display
        self:updateContent()
        self:updateBalance()
    else
        InfoDialog.show(g_i18n:getText("ui_lease_failed"))
    end
end

-- ========================================
-- TERMINATE LEASE FUNCTIONS
-- ========================================

function InGameMenuCombined:onTerminateLeaseClicked()
    if InGameMenuCombined.debug then
        print("--- InGameMenuCombined:onTerminateLeaseClicked")
    end
    
    -- Get the selected rented field
    local index = self.selectedRentedFieldIndex
    if not index then
        InfoDialog.show(g_i18n:getText("ui_terminate_no_selection") or "Please select a leased field to terminate.")
        return
    end
    
    -- Get rented fields from TenantManager
    local rentedFields = {}
    if NXTenantFarmer.tenantManager then
        rentedFields = NXTenantFarmer.tenantManager:fetchTenantFields()
    end
    
    local entry = rentedFields[index]
    
    if not entry or not entry.farmland or not entry.farmland.id then
        if InGameMenuCombined.debug then
            print("--- ERROR: Invalid selected field")
        end
        return
    end
    
    local farmlandId = entry.farmland.id
    local farmlandName = entry.farmland.name or tostring(farmlandId)
    
    -- Show confirmation dialog
    local text = string.format(
        g_i18n:getText("ui_terminate_confirm_text") or "Do you want to terminate the lease for %s? The field will be returned to its owner.",
        farmlandName
    )
    local title = g_i18n:getText("ui_terminate_confirm_title") or "Terminate Lease"
    
    YesNoDialog.show(
        self.onYesNoTerminateLease,
        self,
        text,
        title
    )
end

function InGameMenuCombined:onYesNoTerminateLease(accepted)
    if not accepted then
        return
    end
    
    local index = self.selectedRentedFieldIndex
    
    -- Get rented fields from TenantManager
    local rentedFields = {}
    if NXTenantFarmer.tenantManager then
        rentedFields = NXTenantFarmer.tenantManager:fetchTenantFields()
    end
    
    local entry = rentedFields[index]
    
    if not entry or not entry.farmland or not entry.farmland.id or not entry.lease then
        if InGameMenuCombined.debug then
            print("--- ERROR: Invalid entry or missing lease data")
        end
        return
    end
    
    local farmlandId = entry.farmland.id
    local farmlandName = entry.farmland.name or tostring(farmlandId)
    
    -- ✅ FIX: Get the original owner from the lease agreement
    local originalOwner = entry.lease.originalOwner or FarmlandManager.NO_OWNER_FARM_ID
    
    if InGameMenuCombined.debug then
        print(string.format("--- Confirming termination of lease for farmland %d", farmlandId))
        print(string.format("--- Original owner: %d", originalOwner))
    end
    
    -- ✅ FIX: Pass the originalOwner as the second parameter
    NXTenantFarmer.leaseManager:terminateLease(farmlandId, originalOwner)
    
    if InGameMenuCombined.debug then
        print("✅ Lease terminated successfully")
    end
    
    -- Show success message
    local successText = string.format(
        g_i18n:getText("ui_terminate_success") or "Successfully terminated lease for %s. The field has been returned to its owner.",
        farmlandName
    )
    InfoDialog.show(successText)
    
    -- Clear selection
    self.selectedRentedFieldIndex = nil
    
    -- Refresh the display
    self:updateContent()
    self:updateBalance()
end

-- ========================================
-- TABLE DATA SOURCE FUNCTIONS
-- ========================================

function InGameMenuCombined:updateBalance()
    if self.currentBalanceText and g_currentMission then
        local farmId  = g_currentMission:getFarmId()
        local balance = g_currentMission:getMoney(farmId)
        self.currentBalanceText:setText(g_i18n:formatMoney(balance, 0, true, true))
    end
end

function InGameMenuCombined:getNumberOfSections()
    return 1
end

function InGameMenuCombined:getNumberOfItemsInSection(list, section)
    if list == self.fieldTable then
        return #self.fieldManager:getPlayerFields()
    elseif list == self.rentedFieldsTable then
        return #self.fieldManager:getRentedFields()
    elseif list == self.leaseFieldsTable then
        return #self.fieldManager:getLeaseFields()
    elseif list == self.rentedOutFieldsTable then
        return #self:getRentedOutFields()
    end
    return 0
end

function InGameMenuCombined:populateCellForItemInSection(list, section, index, cell)
    if list == self.fieldTable then
        self:populateFieldCell(cell, index)
    elseif list == self.rentedFieldsTable then
        self:populateRentedFieldCell(cell, index)
    elseif list == self.leaseFieldsTable then
        self:populateLeaseFieldCell(cell, index)
    elseif list == self.rentedOutFieldsTable then
        self:populateRentedOutFieldCell(cell, index)
    end
end

-- ========================================
-- CELL POPULATION HELPERS
-- ========================================

function InGameMenuCombined:populateFieldCell(cell, index)
    local entry = self.fieldManager:getPlayerFields()[index]
    if not entry then return end

    local function safeSetText(n, t)
        local a = cell:getAttribute(n)
        if a and a.setText then a:setText(t) end
    end
    local function safeSetColor(n, c)
        local a = cell:getAttribute(n)
        if a then a.textColor = c end
    end

    safeSetText("farmlandName",  entry.farmland.name)
    safeSetText("farmlandOwner", entry.farmName)
    safeSetColor("farmlandOwner", entry.farmColor)
    safeSetText("farmlandAreaHa", string.format("%.2f %s", g_i18n:getArea(entry.farmlandArea), g_i18n:getAreaUnit()))

    if entry.fieldArea ~= nil then
        safeSetText("fieldAreaHa", string.format("%.2f %s", g_i18n:getArea(entry.fieldArea), g_i18n:getAreaUnit()))
    else
        safeSetText("fieldAreaHa", "--")
    end

    -- Use FieldManager for crop info
    local cropName, stateText, iconFile = self.fieldManager:getCropInfo(entry)
    safeSetText("fieldCrop",      cropName)
    safeSetText("fieldCropState", stateText)

    local iconAttr = cell:getAttribute("ftIcon")
    if iconAttr then
        if iconFile then
            iconAttr:setImageFilename(iconFile)
            iconAttr:setVisible(true)
        else
            iconAttr:setVisible(false)
        end
    end

    -- Rental income: how much the player would earn (or is earning) per month
    local farmlandId = entry.farmland.id
    local incomeText = "--"
    if g_rentManager and g_rentManager:isFarmlandRentedOut(farmlandId) then
        -- Field is currently rented out - show actual income in green
        local agreement = g_rentManager:getRentAgreement(farmlandId)
        incomeText = g_i18n:formatMoney(agreement.price, 0, true, true) .. "/mo"
        safeSetColor("rentalIncome", { 0, 1, 0, 1 })
    elseif g_rentManager then
        -- Field is not rented out - show potential income
        local potentialRent = g_rentManager:priceForFarmland(farmlandId)
        incomeText = g_i18n:formatMoney(potentialRent, 0, true, true) .. "/mo"
        safeSetColor("rentalIncome", { 1, 1, 1, 0.5 })
    end
    safeSetText("rentalIncome", incomeText)
end

function InGameMenuCombined:populateRentedFieldCell(cell, index)
    local entry = self.fieldManager:getRentedFields()[index]
    if not entry then 
        -- No data - show placeholders
        local function safeSetText(n, t)
            local a = cell:getAttribute(n)
            if a and a.setText then a:setText(t) end
        end
        safeSetText("rentedFieldName",    "--")
        safeSetText("rentedLandlord",     "--")
        safeSetText("rentedTenant",       "--")
        safeSetText("rentedFarmlandArea", "--")
        safeSetText("rentedFieldArea",    "--")
        safeSetText("rentedRentCost",     "--")
        safeSetText("rentedDuration",     "--")
        safeSetText("rentedCrop",         "--")
        safeSetText("rentedCropState",    "--")
        return
    end

    local function safeSetText(n, t)
        local a = cell:getAttribute(n)
        if a and a.setText then a:setText(t) end
    end
    local function safeSetColor(n, c)
        local a = cell:getAttribute(n)
        if a then a.textColor = c end
    end

    -- Field name
    safeSetText("rentedFieldName", entry.farmland.name)
    
    -- Landlord (Owner)
    safeSetText("rentedLandlord", entry.ownerName)
    safeSetColor("rentedLandlord", entry.ownerColor)
    
    -- Tenant (always "You")
    safeSetText("rentedTenant", entry.tenantName)
    
    -- Farmland area
    safeSetText("rentedFarmlandArea", string.format("%.2f %s", g_i18n:getArea(entry.farmlandArea), g_i18n:getAreaUnit()))
    
    -- Field area
    if entry.fieldArea ~= nil then
        safeSetText("rentedFieldArea", string.format("%.2f %s", g_i18n:getArea(entry.fieldArea), g_i18n:getAreaUnit()))
    else
        safeSetText("rentedFieldArea", "--")
    end
    
    -- Rent cost
    if NXTenantFarmer.tenantManager then
        local costText = NXTenantFarmer.tenantManager:getFormattedLeaseCost(entry.lease)
        safeSetText("rentedRentCost", costText)
    else
        safeSetText("rentedRentCost", "--")
    end
    
    -- Lease duration
    if NXTenantFarmer.tenantManager then
        local durationText = NXTenantFarmer.tenantManager:getLeaseDuration(entry.lease)
        safeSetText("rentedDuration", durationText)
    else
        safeSetText("rentedDuration", "--")
    end
    
    -- Crop information
    if NXTenantFarmer.tenantManager then
        local cropName, stateText, iconFile = NXTenantFarmer.tenantManager:getCropInfo(entry)
        safeSetText("rentedCrop", cropName)
        safeSetText("rentedCropState", stateText)
        
        local iconAttr = cell:getAttribute("rentedFtIcon")
        if iconAttr then
            if iconFile then
                iconAttr:setImageFilename(iconFile)
                iconAttr:setVisible(true)
            else
                iconAttr:setVisible(false)
            end
        end
    else
        safeSetText("rentedCrop", "--")
        safeSetText("rentedCropState", "--")
    end
end

function InGameMenuCombined:populateLeaseFieldCell(cell, index)
    local entry = self.fieldManager:getLeaseFields()[index]
    if not entry then return end

    local function safeSetText(n, t)
        local a = cell:getAttribute(n)
        if a and a.setText then a:setText(t) end
    end
    local function safeSetColor(n, c)
        local a = cell:getAttribute(n)
        if a then a.textColor = c end
    end

    safeSetText("leaseFarmlandName",  entry.farmland.name)
    safeSetText("leaseFarmlandOwner", entry.farmName)
    safeSetColor("leaseFarmlandOwner", entry.farmColor)
    safeSetText("leaseFarmlandAreaHa", string.format("%.2f %s", g_i18n:getArea(entry.farmlandArea), g_i18n:getAreaUnit()))

    if entry.fieldArea ~= nil then
        safeSetText("leaseFieldAreaHa", string.format("%.2f %s", g_i18n:getArea(entry.fieldArea), g_i18n:getAreaUnit()))
    else
        safeSetText("leaseFieldAreaHa", "--")
    end

    -- Use FieldManager for crop info
    local cropName, stateText, iconFile = self.fieldManager:getCropInfo(entry)
    safeSetText("leaseFieldCrop",      cropName)
    safeSetText("leaseFieldCropState", stateText)

    local iconAttr = cell:getAttribute("leaseFtIcon")
    if iconAttr then
        if iconFile then
            iconAttr:setImageFilename(iconFile)
            iconAttr:setVisible(true)
        else
            iconAttr:setVisible(false)
        end
    end

    -- Calculate and display lease cost
    if NXTenantFarmer.leaseManager and entry.farmland.id then
        local monthlyPrice = NXTenantFarmer.leaseManager:calculateLeasePrice(entry.farmland.id)
        local formattedPrice = g_i18n:formatMoney(monthlyPrice, 0, true, true) .. "/mo"
        safeSetText("leaseCost", formattedPrice)
    else
        safeSetText("leaseCost", "--")
    end
end

function InGameMenuCombined:populateRentedOutFieldCell(cell, index)
    local entries = self:getRentedOutFields()
    local entry   = entries[index]
    if not entry then return end

    local function safeSetText(n, t)
        local a = cell:getAttribute(n)
        if a and a.setText then a:setText(t) end
    end

    safeSetText("rentedOutFieldName",    entry.farmland.name)
    safeSetText("rentedOutFarmlandArea", string.format("%.2f %s", g_i18n:getArea(entry.farmlandArea), g_i18n:getAreaUnit()))

    -- Owner (player's farm)
    local function safeSetColor(n, c)
        local a = cell:getAttribute(n)
        if a then a.textColor = c end
    end
    safeSetText("rentedOutOwner", entry.ownerName or g_i18n:getText("ownerYou"))
    if entry.ownerColor then
        safeSetColor("rentedOutOwner", entry.ownerColor)
    end

    -- Tenant (NPC)
    safeSetText("rentedOutTenant", entry.tenantName or "NPC")

    if entry.fieldArea ~= nil then
        safeSetText("rentedOutFieldArea", string.format("%.2f %s", g_i18n:getArea(entry.fieldArea), g_i18n:getAreaUnit()))
    else
        safeSetText("rentedOutFieldArea", "--")
    end

    -- Crop info
    safeSetText("rentedOutCrop",      entry.cropName or "--")
    safeSetText("rentedOutCropState", "--")

    local iconAttr = cell:getAttribute("rentedOutFtIcon")
    if iconAttr then
        if entry.fruitType then
            iconAttr:setImageFilename(entry.fruitType.fillType.hudOverlayFilename)
            iconAttr:setVisible(true)
        else
            iconAttr:setVisible(false)
        end
    end

    -- Rental income (what the NPC pays the player each month)
    safeSetText("rentedOutIncome",   g_i18n:formatMoney(entry.monthlyRent, 0, true, true) .. "/mo")

    -- Tenancy duration
    local dur = entry.duration or 0
    if dur == 1 then
        safeSetText("rentedOutDuration", "1 " .. g_i18n:getText("ui_month"))
    else
        safeSetText("rentedOutDuration", dur .. " " .. g_i18n:getText("ui_months"))
    end
end

function InGameMenuCombined:onListSelectionChanged(list, section, index)
    if list == self.fieldTable then
        self.selectedFieldIndex = index
    elseif list == self.rentedFieldsTable then
        self.selectedRentedFieldIndex = index
        
        -- Enable/disable terminate lease button based on selection
        if self.subCategoryPaging.state == self.CATEGORIES.RENTED_FIELDS then
            self.terminateLeaseButtonInfo.disabled = (index == nil)
            self:setMenuButtonInfoDirty()
        end
    elseif list == self.leaseFieldsTable then
        self.selectedLeaseFieldIndex = index
    elseif list == self.rentedOutFieldsTable then
        self.selectedRentedOutFieldIndex = index
        -- Terminate Tenancy button is managed by RentManager.lua hook
        self:setMenuButtonInfoDirty()
    end
end

function InGameMenuCombined:onListItemDoubleClick(list, section, index)
    -- Warp camera to the field centre when a row is double-clicked
    local entry = nil
    if list == self.fieldTable then
        entry = self.fieldManager:getPlayerFields()[index]
    elseif list == self.leaseFieldsTable then
        entry = self.fieldManager:getLeaseFields()[index]
    end

    if entry and entry.farmland.field ~= nil and g_currentMission.controlledVehicle == nil then
        local x, z = entry.farmland.field:getCenterOfFieldWorldPosition()
        local y = getTerrainHeightAtWorldPos(g_currentMission.terrainRootNode, x, 0, z)
        -- Nudge the camera up to a comfortable overview height
        g_currentMission.player:moveTo(x, y + 10, z)
    end
end