-- ============================================================================
-- InGameMenuNXTenantFarmer.lua
-- The "Tenant Farmer" page of the in-game menu.
--   1 My Land      land you own: in hand, advertised or let
--   2 Tenders      NPC applicants for land you advertised
--   3 Tenancies    land you rent from NPCs / land you let to NPCs
--   4 Land to Let  the NPC letting market
--   5 Settings
-- All decisions go through g_nxTenancy:requestAction (server-validated).
-- ============================================================================

InGameMenuNXTenancy = {}
InGameMenuNXTenancy._mt = Class(InGameMenuNXTenancy, TabbedMenuFrameElement)

local C = NXTenancyConfig
local U = NXTenancyUtil
local D = NXTenancyData
local M = NXTenancyManager

InGameMenuNXTenancy.PAGE_MY_LAND   = 1
InGameMenuNXTenancy.PAGE_TENDERS   = 2
InGameMenuNXTenancy.PAGE_TENANCIES = 3
InGameMenuNXTenancy.PAGE_MARKET    = 4
InGameMenuNXTenancy.PAGE_SETTINGS  = 5
InGameMenuNXTenancy.NUM_PAGES      = 5

InGameMenuNXTenancy.REFRESH_MS = 5000

local P = InGameMenuNXTenancy

function InGameMenuNXTenancy.new(i18n, messageCenter)
    local self = InGameMenuNXTenancy:superClass().new(nil, InGameMenuNXTenancy._mt)
    self.name          = "InGameMenuNXTenancy"
    self.i18n          = i18n
    self.messageCenter = messageCenter

    self.pages  = {}
    self.tabs   = {}
    self.rows   = { myLand = {}, tenders = {}, rentIn = {}, letOut = {}, market = {} }
    self.sel    = {}
    self.sort   = { myLand = { col = "number", asc = true }, market = { col = "number", asc = true } }
    self.tenancyFocus = "in"
    self.refreshTimer = 0
    self.needsRefresh = true
    self.currentPage  = P.PAGE_MY_LAND

    local function btn(textKey, action, cb)
        return { text = U.text(textKey), inputAction = action, callback = cb }
    end
    self.btnBack     = { inputAction = InputAction.MENU_BACK }
    self.btnRefresh  = btn("nxt_btn_refresh", InputAction.MENU_EXTRA_1, function() self:refresh() end)
    self.btnAdvert   = btn("nxt_btn_advertise", InputAction.MENU_ACCEPT, function() self:onAdvertClicked() end)
    self.btnLandInfo = btn("nxt_btn_details", InputAction.MENU_ACTIVATE, function() self:onMyLandDetails() end)
    self.btnAccept   = btn("nxt_btn_accept_offer", InputAction.MENU_ACCEPT, function() self:onAcceptOffer() end)
    self.btnReject   = btn("nxt_btn_reject_offer", InputAction.MENU_ACTIVATE, function() self:onRejectOffer() end)
    self.btnOfferInfo = btn("nxt_btn_details", InputAction.MENU_EXTRA_2, function() self:onOfferDetails() end)
    self.btnTenInfo  = btn("nxt_btn_details", InputAction.MENU_ACCEPT, function() self:onTenancyDetails() end)
    self.btnNotice   = btn("nxt_btn_notice", InputAction.MENU_ACTIVATE, function() self:onServeNotice() end)
    self.btnSurrender = btn("nxt_btn_surrender", InputAction.MENU_EXTRA_2, function() self:onSurrender() end)
    self.btnTake     = btn("nxt_btn_take", InputAction.MENU_ACCEPT, function() self:onTakeListing() end)
    self.btnMarketInfo = btn("nxt_btn_details", InputAction.MENU_ACTIVATE, function() self:onListingDetails() end)

    self:setMenuButtonInfo({ self.btnBack, self.btnRefresh })
    return self
end

function InGameMenuNXTenancy:copyAttributes(src)
    InGameMenuNXTenancy:superClass().copyAttributes(self, src)
    self.i18n = src.i18n
end

function InGameMenuNXTenancy:onGuiSetupFinished()
    InGameMenuNXTenancy:superClass().onGuiSetupFinished(self)
    for _, list in ipairs({ self.myLandTable, self.tenderTable, self.rentInTable, self.letOutTable, self.marketTable }) do
        if list ~= nil then
            list:setDataSource(self)
            list:setDelegate(self)
        end
    end
end

function InGameMenuNXTenancy:initialize()
    self.tabs  = { self.tabMyLand, self.tabTenders, self.tabTenancies, self.tabMarket, self.tabSettings }
    self.pages = { self.pageMyLand, self.pageTenders, self.pageTenancies, self.pageMarket, self.pageSettings }

    for key = 1, P.NUM_PAGES do
        self.subCategoryPaging:addText(tostring(key))
        local tab = self.tabs[key]
        local bg = tab:getDescendantByName("background")
        if bg ~= nil then bg:setSize(tab.size[1], tab.size[2]) end
        tab.onClickCallback = function() self:updateSubCategoryPages(key) end
    end
    self.subCategoryPaging:setSize(self.subCategoryBox.maxFlowSize + 140 * g_pixelSizeScaledX)

    if g_nxTenancy ~= nil then
        self:bindManager(g_nxTenancy)
    end
end

-- called for every new savegame session
function InGameMenuNXTenancy:bindManager(manager)
    if self.boundManager == manager then return end
    self.boundManager = manager
    manager:addChangeListener(function() self.needsRefresh = true end)
end

function InGameMenuNXTenancy:onFrameOpen()
    InGameMenuNXTenancy:superClass().onFrameOpen(self)
    if g_nxTenancy ~= nil then self:bindManager(g_nxTenancy) end
    self:refresh()
    self:updateSubCategoryPages(self.currentPage or P.PAGE_MY_LAND)
    local layout = self.pages[self.currentPage]:getDescendantByName("layout")
    if layout ~= nil then FocusManager:setFocus(layout) end
end

function InGameMenuNXTenancy:update(dt)
    InGameMenuNXTenancy:superClass().update(self, dt)
    self.refreshTimer = self.refreshTimer + dt
    if self.needsRefresh or self.refreshTimer >= P.REFRESH_MS then
        self:refresh()
    end
end

-- ============================================================================
-- Page switching and buttons
-- ============================================================================
function InGameMenuNXTenancy:updateSubCategoryPages(state)
    for i = 1, P.NUM_PAGES do
        self.pages[i]:setVisible(i == state)
        self.tabs[i]:setSelected(i == state)
    end
    self.subCategoryPaging.state = state
    self.currentPage = state
    self:updateButtons()
    if state == P.PAGE_SETTINGS then
        self:updateSettingsContent()
    end
end

function InGameMenuNXTenancy:updateButtons()
    local page = self.currentPage
    local list = { self.btnBack, self.btnRefresh }

    if page == P.PAGE_MY_LAND then
        local row = self:selectedRow("myLand")
        self.btnAdvert.disabled = row == nil or row.agreement ~= nil
        self.btnAdvert.text = U.text((row ~= nil and row.advert ~= nil) and "nxt_btn_withdraw" or "nxt_btn_advertise")
        self.btnLandInfo.disabled = row == nil
        list[#list + 1] = self.btnAdvert
        list[#list + 1] = self.btnLandInfo
    elseif page == P.PAGE_TENDERS then
        local row = self:selectedRow("tenders")
        self.btnAccept.disabled = row == nil
        self.btnReject.disabled = row == nil
        self.btnOfferInfo.disabled = row == nil
        list[#list + 1] = self.btnAccept
        list[#list + 1] = self.btnReject
        list[#list + 1] = self.btnOfferInfo
    elseif page == P.PAGE_TENANCIES then
        local row = self:selectedTenancy()
        self.btnTenInfo.disabled = row == nil
        self.btnNotice.disabled = row == nil or row.agreement.noticeEndMonth >= 0
        self.btnSurrender.disabled = row == nil
        list[#list + 1] = self.btnTenInfo
        list[#list + 1] = self.btnNotice
        list[#list + 1] = self.btnSurrender
    elseif page == P.PAGE_MARKET then
        local row = self:selectedRow("market")
        self.btnTake.disabled = row == nil
        self.btnMarketInfo.disabled = row == nil
        list[#list + 1] = self.btnTake
        list[#list + 1] = self.btnMarketInfo
    elseif page == P.PAGE_SETTINGS then
        list = { self.btnBack }
    end

    self:setMenuButtonInfo(list)
    self:setMenuButtonInfoDirty()
end

function InGameMenuNXTenancy:updateBalance()
    if self.currentBalanceText ~= nil and g_currentMission ~= nil then
        self.currentBalanceText:setText(U.money(g_currentMission:getMoney(U.playerFarmId())))
    end
end

-- ============================================================================
-- Data
-- ============================================================================
local function cropInfo(farmland)
    local ft, growth = U.sampleCrop(farmland)
    return U.cropName(ft), U.growthStateText(ft, growth), U.cropIcon(ft)
end

local function farmlandNumber(farmland)
    return tonumber(farmland ~= nil and farmland.name or "") or (farmland ~= nil and farmland.id or 0)
end

function InGameMenuNXTenancy:refresh()
    self.refreshTimer = 0
    self.needsRefresh = false
    local m = g_nxTenancy
    local farmId = U.playerFarmId()
    self.rows = { myLand = {}, tenders = {}, rentIn = {}, letOut = {}, market = {} }

    if m ~= nil and farmId ~= nil and farmId ~= FarmManager.SPECTATOR_FARM_ID and g_farmlandManager ~= nil then
        -- My Land: owned land plus land owned but let to an NPC
        for _, farmland in pairs(g_farmlandManager.farmlands) do
            if farmland.showOnFarmlandsScreen ~= false then
                local a = m:getAgreementByFarmland(farmland.id)
                local owner = U.getOwner(farmland.id)
                local mine = (owner == farmId and (a == nil or a.direction ~= C.DIR_IN))
                    or (a ~= nil and a.direction == C.DIR_OUT and a.landlordFarmId == farmId)
                if mine then
                    local row = { farmland = farmland, agreement = a, advert = m:getAdvert(farmland.id) }
                    row.area = U.fieldAreaHa(farmland)
                    row.crop, row.cropState, row.icon = cropInfo(farmland)
                    row.marketRent = m:marketRent(farmland)
                    table.insert(self.rows.myLand, row)
                end
            end
        end
        self:sortRows(self.rows.myLand, self.sort.myLand)

        for _, o in ipairs(m:getOffersFor(farmId)) do
            table.insert(self.rows.tenders, { offer = o, farmland = U.getFarmland(o.farmlandId) })
        end

        for _, dir in ipairs({ C.DIR_IN, C.DIR_OUT }) do
            local target = dir == C.DIR_IN and self.rows.rentIn or self.rows.letOut
            for _, a in ipairs(m:getAgreementsFor(farmId, dir)) do
                local farmland = U.getFarmland(a.farmlandId)
                local row = { agreement = a, farmland = farmland, area = U.fieldAreaHa(farmland) }
                row.crop, row.cropState, row.icon = cropInfo(farmland)
                table.insert(target, row)
            end
        end

        for _, l in ipairs(m:getListings()) do
            local farmland = U.getFarmland(l.farmlandId)
            if farmland ~= nil then
                local row = { listing = l, farmland = farmland, area = U.fieldAreaHa(farmland), marketRent = l.annualRent }
                row.crop, row.cropState, row.icon = cropInfo(farmland)
                table.insert(self.rows.market, row)
            end
        end
        self:sortRows(self.rows.market, self.sort.market)
    end

    for _, list in ipairs({ self.myLandTable, self.tenderTable, self.rentInTable, self.letOutTable, self.marketTable }) do
        if list ~= nil then list:reloadData() end
    end
    self:updateFooters()
    self:updateBalance()
    self:updateButtons()
    if self.currentPage == P.PAGE_SETTINGS then self:updateSettingsContent() end
end

function InGameMenuNXTenancy:sortRows(rows, sort)
    table.sort(rows, function(a, b)
        local va, vb
        if sort.col == "area" then
            va, vb = a.area or 0, b.area or 0
        elseif sort.col == "crop" then
            va, vb = a.crop or "", b.crop or ""
        elseif sort.col == "rent" then
            va, vb = a.marketRent or 0, b.marketRent or 0
        else
            va, vb = farmlandNumber(a.farmland), farmlandNumber(b.farmland)
        end
        if va == vb then
            return farmlandNumber(a.farmland) < farmlandNumber(b.farmland)
        end
        if sort.asc then return va < vb end
        return va > vb
    end)
end

local function toggleSort(sort, col)
    if sort.col == col then
        sort.asc = not sort.asc
    else
        sort.col = col
        sort.asc = not (col == "area" or col == "rent")
    end
end

function InGameMenuNXTenancy:onClickSortMyLandNumber() toggleSort(self.sort.myLand, "number") self:refresh() end
function InGameMenuNXTenancy:onClickSortMyLandArea()   toggleSort(self.sort.myLand, "area")   self:refresh() end
function InGameMenuNXTenancy:onClickSortMyLandCrop()   toggleSort(self.sort.myLand, "crop")   self:refresh() end
function InGameMenuNXTenancy:onClickSortMarketNumber() toggleSort(self.sort.market, "number") self:refresh() end
function InGameMenuNXTenancy:onClickSortMarketArea()   toggleSort(self.sort.market, "area")   self:refresh() end
function InGameMenuNXTenancy:onClickSortMarketCrop()   toggleSort(self.sort.market, "crop")   self:refresh() end
function InGameMenuNXTenancy:onClickSortMarketRent()   toggleSort(self.sort.market, "rent")   self:refresh() end

function InGameMenuNXTenancy:updateFooters()
    local m = g_nxTenancy
    if m == nil then return end

    local inHandN, inHandHa, letN, letHa, advertN = 0, 0, 0, 0, 0
    for _, row in ipairs(self.rows.myLand) do
        if row.agreement ~= nil then
            letN, letHa = letN + 1, letHa + row.area
        else
            inHandN, inHandHa = inHandN + 1, inHandHa + row.area
            if row.advert ~= nil then advertN = advertN + 1 end
        end
    end

    local payable, receivable, arrears, received = 0, 0, 0, 0
    for _, row in ipairs(self.rows.rentIn) do payable = payable + m:annualEquivalent(row.agreement) end
    for _, row in ipairs(self.rows.letOut) do
        local a = row.agreement
        receivable = receivable + m:annualEquivalent(a)
        arrears = arrears + a.arrears
        received = received + a.totalPaid + a.totalShare
    end

    local function set(el, text) if el ~= nil then el:setText(text) end end
    set(self.mlFootInHand, string.format("%d · %s", inHandN, U.area(inHandHa)))
    set(self.mlFootLet, string.format("%d · %s", letN, U.area(letHa)))
    set(self.mlFootRentRoll, U.money(receivable) .. U.text("nxt_per_year"))
    set(self.mlFootAdvertised, tostring(advertN))
    set(self.tnFootPayable, U.money(payable) .. U.text("nxt_per_year"))
    set(self.tnFootReceivable, U.money(receivable) .. U.text("nxt_per_year"))
    set(self.tnFootArrears, U.money(arrears))
    set(self.tnFootReceived, U.money(received))
    set(self.mkFootCount, tostring(#self.rows.market))
    set(self.mkFootIndex, string.format("%.1f%%", (m.rentIndex - 1) * 100))
end

-- ============================================================================
-- Lists
-- ============================================================================
function InGameMenuNXTenancy:rowsForList(list)
    if list == self.myLandTable then return self.rows.myLand, "myLand" end
    if list == self.tenderTable then return self.rows.tenders, "tenders" end
    if list == self.rentInTable then return self.rows.rentIn, "rentIn" end
    if list == self.letOutTable then return self.rows.letOut, "letOut" end
    if list == self.marketTable then return self.rows.market, "market" end
    return {}, nil
end

function InGameMenuNXTenancy:selectedRow(key)
    local idx = self.sel[key]
    if idx == nil then return nil end
    return self.rows[key][idx]
end

function InGameMenuNXTenancy:selectedTenancy()
    local row = self:selectedRow(self.tenancyFocus == "out" and "letOut" or "rentIn")
    if row == nil then
        row = self:selectedRow(self.tenancyFocus == "out" and "rentIn" or "letOut")
    end
    return row
end

function InGameMenuNXTenancy:getNumberOfSections()
    return 1
end

function InGameMenuNXTenancy:getNumberOfItemsInSection(list, section)
    local rows = self:rowsForList(list)
    return #rows
end

function InGameMenuNXTenancy:onListSelectionChanged(list, section, index)
    local _, key = self:rowsForList(list)
    if key == nil then return end
    self.sel[key] = index
    if key == "rentIn" then self.tenancyFocus = "in" end
    if key == "letOut" then self.tenancyFocus = "out" end
    self:updateButtons()
end

function InGameMenuNXTenancy:onListItemDoubleClick(list, section, index)
    local _, key = self:rowsForList(list)
    self.sel[key] = index
    if key == "myLand" then self:onMyLandDetails()
    elseif key == "tenders" then self:onOfferDetails()
    elseif key == "rentIn" or key == "letOut" then
        self.tenancyFocus = key == "rentIn" and "in" or "out"
        self:onTenancyDetails()
    elseif key == "market" then self:onListingDetails() end
end

local function setText(cell, name, text, color)
    local el = cell:getAttribute(name)
    if el == nil then return end
    if el.setText ~= nil then el:setText(text or "") end
    if color ~= nil then el.textColor = color end
end

local function setIcon(cell, name, file)
    local el = cell:getAttribute(name)
    if el == nil then return end
    if file ~= nil then
        el:setImageFilename(file)
        el:setVisible(true)
    else
        el:setVisible(false)
    end
end

local COLOR_GOOD  = { 0.3, 1, 0.3, 1 }
local COLOR_WARN  = { 1, 0.8, 0, 1 }
local COLOR_BAD   = { 1, 0.4, 0.4, 1 }
local COLOR_PLAIN = { 1, 1, 1, 1 }
local COLOR_DIM   = { 1, 1, 1, 0.5 }

function InGameMenuNXTenancy:rentTypeText(rec)
    if rec.rentType == C.RENT_CROP_SHARE then
        return U.text("nxt_share_pct", rec.sharePct)
    end
    return U.text(C.RENT_TYPE_KEYS[rec.rentType] or "nxt_rent_cash")
end

function InGameMenuNXTenancy:rentText(rec)
    if rec.rentType == C.RENT_CROP_SHARE then
        return "~" .. U.money(g_nxTenancy:annualEquivalent(rec))
    end
    return U.money(rec.annualRent)
end

function InGameMenuNXTenancy:termText(a)
    local m = g_nxTenancy
    if a.termMonths > 0 and m:isInFixedTerm(a) then
        return U.months(m:termEndMonth(a) - m.monthCounter)
    end
    return U.text("nxt_periodic")
end

function InGameMenuNXTenancy:statusText(a)
    local m = g_nxTenancy
    if a.noticeEndMonth >= 0 then
        local key = a.noticeReason == M.REASON_ARREARS and "nxt_status_notice_arrears" or "nxt_status_notice"
        return U.text(key, U.months(a.noticeEndMonth - m.monthCounter)), COLOR_BAD
    end
    if a.arrears > 0 then
        return U.text("nxt_status_arrears", U.money(a.arrears)), COLOR_BAD
    end
    if a.direction == C.DIR_OUT and NXTenancyCrews ~= nil then
        local work, completion = NXTenancyCrews.getFieldActivity(a.farmlandId)
        if work ~= nil then
            return U.text("nxt_status_crew", work, math.floor((completion or 0) * 100 + 0.5)), COLOR_GOOD
        end
    end
    if m:isInFixedTerm(a) then
        return U.text("nxt_status_fixed"), COLOR_GOOD
    end
    return U.text("nxt_status_periodic"), COLOR_WARN
end

function InGameMenuNXTenancy:populateCellForItemInSection(list, section, index, cell)
    local rows, key = self:rowsForList(list)
    local row = rows[index]
    if row == nil then return end
    local m = g_nxTenancy

    if key == "myLand" then
        local a, adv = row.agreement, row.advert
        setText(cell, "mlField", row.farmland.name)
        if a ~= nil then
            setText(cell, "mlStatus", U.text("nxt_status_let_to", a.counterpartyName), COLOR_WARN)
            setText(cell, "mlRent", self:rentText(a) .. U.text("nxt_per_year"), COLOR_GOOD)
            setText(cell, "mlTerm", self:termText(a))
        elseif adv ~= nil then
            setText(cell, "mlStatus", U.text("nxt_status_advertised", m:countOffers(adv)), COLOR_GOOD)
            setText(cell, "mlRent", U.money(row.marketRent) .. U.text("nxt_per_year"), COLOR_DIM)
            setText(cell, "mlTerm", "--")
        else
            setText(cell, "mlStatus", U.text(row.area > 0 and "nxt_status_in_hand" or "nxt_status_no_field"), COLOR_PLAIN)
            setText(cell, "mlRent", row.area > 0 and (U.money(row.marketRent) .. U.text("nxt_per_year")) or "--", COLOR_DIM)
            setText(cell, "mlTerm", "--")
        end
        setText(cell, "mlArea", row.area > 0 and U.area(row.area) or "--")
        setText(cell, "mlCrop", row.crop)
        setText(cell, "mlCropState", row.cropState)
        setIcon(cell, "mlIcon", row.icon)

    elseif key == "tenders" then
        local o = row.offer
        setText(cell, "tdField", row.farmland ~= nil and row.farmland.name or "?")
        setText(cell, "tdName", o.name)
        setText(cell, "tdType", self:rentTypeText(o))
        setText(cell, "tdOffer", self:rentText(o) .. U.text("nxt_per_year"), COLOR_GOOD)
        setText(cell, "tdTerm", U.months(o.termMonths))
        setText(cell, "tdPayment", U.text(C.PAY_SCHEDULE_KEYS[o.schedule]))
        setText(cell, "tdDeposit", o.deposit > 0 and U.money(o.deposit) or "--")
        local rg, sg = U.reliabilityGrade(o.reliability), U.skillGrade(o.skill)
        setText(cell, "tdReliability", rg, (rg == "A" or rg == "B") and COLOR_GOOD or COLOR_BAD)
        setText(cell, "tdSkill", sg, (sg == "A" or sg == "B") and COLOR_GOOD or COLOR_WARN)
        setText(cell, "tdExpires", U.months(math.max(0, o.expiresMonth - m.monthCounter)))

    elseif key == "rentIn" or key == "letOut" then
        local a = row.agreement
        setText(cell, "tnField", row.farmland ~= nil and row.farmland.name or "?")
        setText(cell, "tnParty", a.counterpartyName)
        setText(cell, "tnType", self:rentTypeText(a))
        setText(cell, "tnArea", U.area(row.area))
        setText(cell, "tnRent", self:rentText(a))
        setText(cell, "tnCrop", row.crop)
        setIcon(cell, "tnIcon", row.icon)
        local status, color = self:statusText(a)
        setText(cell, "tnStatus", status, color)
        local dueP, amount = m:nextRentDue(a)
        if dueP ~= nil then
            setText(cell, "tnNext", string.format("%s %s", U.periodName(dueP), U.money(amount)))
        else
            setText(cell, "tnNext", U.text("nxt_at_harvest"))
        end
        setText(cell, "tnTerm", self:termText(a))

    elseif key == "market" then
        local l = row.listing
        setText(cell, "mkField", row.farmland.name)
        setText(cell, "mkLandlord", l.landlordName)
        setText(cell, "mkArea", U.area(row.area))
        setText(cell, "mkCrop", row.crop)
        setText(cell, "mkCropState", row.cropState)
        setIcon(cell, "mkIcon", row.icon)
        setText(cell, "mkTerm", U.months(l.termMonths))
        setText(cell, "mkPayment", U.text(C.PAY_SCHEDULE_KEYS[l.schedule]))
        setText(cell, "mkRent", U.money(l.annualRent) .. U.text("nxt_per_year"), COLOR_WARN)
    end
end

-- ============================================================================
-- Confirmations
-- ============================================================================
function InGameMenuNXTenancy:confirm(text, title, action, a1, a2)
    self.pending = { action = action, a1 = a1, a2 = a2 }
    YesNoDialog.show(self.onConfirmResult, self, text, title)
end

function InGameMenuNXTenancy:onConfirmResult(yes)
    local p = self.pending
    self.pending = nil
    if yes and p ~= nil and g_nxTenancy ~= nil then
        g_nxTenancy:requestAction(p.action, p.a1, p.a2)
        self.needsRefresh = true
    end
end

local function info(lines)
    InfoDialog.show(table.concat(lines, "\n"))
end

-- ============================================================================
-- My Land actions
-- ============================================================================
function InGameMenuNXTenancy:onAdvertClicked()
    local row = self:selectedRow("myLand")
    if row == nil or row.agreement ~= nil then return end
    local name = row.farmland.name
    if row.advert ~= nil then
        self:confirm(U.text("nxt_confirm_withdraw", name), U.text("nxt_btn_withdraw"), M.ACTION_WITHDRAW, row.farmland.id)
    else
        if row.area <= 0 then
            InfoDialog.show(U.text("nxt_msg_no_field"))
            return
        end
        self:confirm(U.text("nxt_confirm_advertise", name, U.money(row.marketRent)), U.text("nxt_btn_advertise"),
            M.ACTION_ADVERTISE, row.farmland.id)
    end
end

function InGameMenuNXTenancy:onMyLandDetails()
    local row = self:selectedRow("myLand")
    if row == nil then return end
    if row.agreement ~= nil then
        self:showAgreementDetails(row.agreement)
        return
    end
    local m = g_nxTenancy
    local farmland = row.farmland
    local area = math.max(farmland.areaInHa or 0, 0.01)
    info({
        U.text("nxt_det_land_title", farmland.name),
        U.text("nxt_det_land_value", U.money(farmland.price), U.money(farmland.price / area)),
        U.text("nxt_det_field_area", U.area(row.area)),
        U.text("nxt_det_market_rent", U.money(row.marketRent), U.money(m:marketRentPerHa(farmland))),
        U.text("nxt_det_market_basis", m:getSetting("rentYieldPct"), math.floor(C.RENT_SHARE_OF_GROSS * 100)),
        row.advert ~= nil and U.text("nxt_det_advertised", m:countOffers(row.advert)) or U.text("nxt_det_how_to_let"),
    })
end

-- ============================================================================
-- Tenders
-- ============================================================================
function InGameMenuNXTenancy:offerSummary(o)
    local m = g_nxTenancy
    local farmland = U.getFarmland(o.farmlandId)
    local market = m:marketRent(farmland)
    local annual = m:annualEquivalent(o)
    local arch = C.ARCHETYPES[o.archetype]
    local lines = {
        U.text("nxt_det_offer_title", o.name, arch ~= nil and U.text(arch.key) or ""),
        U.text("nxt_det_field", farmland ~= nil and farmland.name or "?", U.area(U.fieldAreaHa(farmland))),
    }
    if o.rentType == C.RENT_CROP_SHARE then
        lines[#lines + 1] = U.text("nxt_det_offer_share", o.sharePct, U.money(annual))
    elseif o.rentType == C.RENT_FLEX then
        lines[#lines + 1] = U.text("nxt_det_offer_flex", U.money(o.annualRent), math.floor(C.FLEX_BONUS_RATE * 100))
    else
        lines[#lines + 1] = U.text("nxt_det_offer_cash", U.money(o.annualRent))
    end
    if market > 0 then
        lines[#lines + 1] = U.text("nxt_det_vs_market", math.floor(annual / market * 100 + 0.5), U.money(market))
    end
    lines[#lines + 1] = U.text("nxt_det_terms", U.months(o.termMonths), U.text(C.PAY_SCHEDULE_KEYS[o.schedule]))
    lines[#lines + 1] = U.text("nxt_det_grades", U.reliabilityGrade(o.reliability), U.skillGrade(o.skill), U.careGrade(o.care))
    lines[#lines + 1] = o.deposit > 0 and U.text("nxt_det_deposit", U.money(o.deposit)) or U.text("nxt_det_no_deposit")
    if o.rentType ~= C.RENT_CROP_SHARE then
        local first = o.annualRent * U.monthsToNextRentDay(o.schedule, U.currentPeriod()) / 12
        lines[#lines + 1] = U.text("nxt_det_first_payment", U.money(first))
    end
    return lines
end

function InGameMenuNXTenancy:onOfferDetails()
    local row = self:selectedRow("tenders")
    if row == nil then return end
    info(self:offerSummary(row.offer))
end

function InGameMenuNXTenancy:onAcceptOffer()
    local row = self:selectedRow("tenders")
    if row == nil then return end
    local lines = self:offerSummary(row.offer)
    lines[#lines + 1] = ""
    lines[#lines + 1] = U.text("nxt_confirm_accept")
    self:confirm(table.concat(lines, "\n"), U.text("nxt_btn_accept_offer"), M.ACTION_ACCEPT_OFFER, row.offer.id)
end

function InGameMenuNXTenancy:onRejectOffer()
    local row = self:selectedRow("tenders")
    if row == nil then return end
    self:confirm(U.text("nxt_confirm_reject", row.offer.name), U.text("nxt_btn_reject_offer"), M.ACTION_REJECT_OFFER, row.offer.id)
end

-- ============================================================================
-- Tenancies
-- ============================================================================
function InGameMenuNXTenancy:showAgreementDetails(a)
    local m = g_nxTenancy
    local farmland = U.getFarmland(a.farmlandId)
    local isOut = a.direction == C.DIR_OUT
    local lines = {}

    if isOut then
        local arch = C.ARCHETYPES[a.archetype]
        lines[#lines + 1] = U.text("nxt_det_let_title", farmland and farmland.name or "?", a.counterpartyName,
            arch ~= nil and U.text(arch.key) or "")
    else
        lines[#lines + 1] = U.text("nxt_det_rent_title", farmland and farmland.name or "?", a.counterpartyName)
    end

    if a.rentType == C.RENT_CROP_SHARE then
        lines[#lines + 1] = U.text("nxt_det_offer_share", a.sharePct, U.money(m:annualEquivalent(a)))
    elseif a.rentType == C.RENT_FLEX then
        lines[#lines + 1] = U.text("nxt_det_offer_flex", U.money(a.annualRent), math.floor(C.FLEX_BONUS_RATE * 100))
    else
        local area = math.max(U.fieldAreaHa(farmland), 0.01)
        lines[#lines + 1] = U.text("nxt_det_cash_rent", U.money(a.annualRent), U.money(a.annualRent / area),
            U.text(C.PAY_SCHEDULE_KEYS[a.schedule]))
    end

    if a.termMonths > 0 and m:isInFixedTerm(a) then
        lines[#lines + 1] = U.text("nxt_det_term_fixed", U.months(a.termMonths), U.months(m:termEndMonth(a) - m.monthCounter))
    else
        lines[#lines + 1] = U.text("nxt_det_term_periodic", U.months(m.monthCounter - a.startMonth))
    end

    local dueP, amount = m:nextRentDue(a)
    if dueP ~= nil then
        lines[#lines + 1] = U.text("nxt_det_next_rent", U.periodName(dueP), U.money(amount))
        local nextReview = a.lastReviewMonth + C.RENT_REVIEW_MONTHS - m.monthCounter
        lines[#lines + 1] = U.text("nxt_det_review", U.months(math.max(0, nextReview)))
    end

    if isOut then
        lines[#lines + 1] = U.text("nxt_det_grades", U.reliabilityGrade(a.reliability), U.skillGrade(a.skill), U.careGrade(a.care))
        lines[#lines + 1] = U.text("nxt_det_relationship", math.floor(a.relationship), a.contractsDone)
        lines[#lines + 1] = U.text("nxt_det_money_out", U.money(a.totalPaid), U.money(a.totalShare),
            U.money(a.deposit), U.money(a.arrears))
        lines[#lines + 1] = U.text("nxt_det_payments", a.onTimePayments, a.missedPayments)
    else
        lines[#lines + 1] = U.text("nxt_det_money_in", U.money(a.totalPaid))
    end

    if a.noticeEndMonth >= 0 then
        local who = a.noticeBy == M.NOTICE_LANDLORD and "nxt_landlord" or "nxt_tenant"
        lines[#lines + 1] = U.text("nxt_det_notice", U.text(who), U.months(a.noticeEndMonth - m.monthCounter))
    else
        local endM = m:lawfulNoticeEnd(a, m:getSetting("noticeMonths"))
        lines[#lines + 1] = U.text("nxt_det_notice_would_end", U.months(endM - m.monthCounter))
    end

    local tenantRight = U.tenantRightValue(farmland)
    if isOut then
        lines[#lines + 1] = U.text("nxt_det_exit_out", U.money(m:surrenderPremium(a)), U.money(tenantRight),
            U.money(m:dilapidations(a)))
    else
        lines[#lines + 1] = U.text("nxt_det_exit_in", U.money(m:surrenderPremium(a)), U.money(tenantRight))
    end

    local history = D.getHistory(a)
    if #history > 0 then
        lines[#lines + 1] = U.text("nxt_det_history")
        for i = math.max(1, #history - 3), #history do
            local h = history[i]
            local ago = m.monthCounter - h.month
            lines[#lines + 1] = string.format("  %s: %s", ago <= 0 and U.text("nxt_this_month") or U.text("nxt_months_ago", ago), h.text)
        end
    end
    info(lines)
end

function InGameMenuNXTenancy:onTenancyDetails()
    local row = self:selectedTenancy()
    if row ~= nil then self:showAgreementDetails(row.agreement) end
end

function InGameMenuNXTenancy:onServeNotice()
    local row = self:selectedTenancy()
    if row == nil then return end
    local m = g_nxTenancy
    local a = row.agreement
    local name = row.farmland ~= nil and row.farmland.name or "?"
    local text
    if a.direction == C.DIR_OUT and m:isInBreach(a) then
        text = U.text("nxt_confirm_notice_arrears", a.counterpartyName, U.money(a.arrears), U.months(C.ARREARS_NOTICE_MONTHS))
    else
        local endM = m:lawfulNoticeEnd(a, m:getSetting("noticeMonths"))
        local key = a.direction == C.DIR_OUT and "nxt_confirm_notice_out" or "nxt_confirm_notice_in"
        text = U.text(key, name, U.months(endM - m.monthCounter))
        if a.direction == C.DIR_OUT then
            text = text .. "\n" .. U.text("nxt_confirm_notice_tenant_right")
        end
    end
    self:confirm(text, U.text("nxt_btn_notice"), M.ACTION_SERVE_NOTICE, a.id)
end

function InGameMenuNXTenancy:onSurrender()
    local row = self:selectedTenancy()
    if row == nil then return end
    local m = g_nxTenancy
    local a = row.agreement
    local name = row.farmland ~= nil and row.farmland.name or "?"
    local premium = m:surrenderPremium(a)
    local tenantRight = U.tenantRightValue(row.farmland)
    local text
    if a.direction == C.DIR_OUT then
        text = U.text("nxt_confirm_surrender_out", a.counterpartyName, name, U.money(premium), U.money(tenantRight),
            U.money(m:dilapidations(a)))
    else
        text = U.text("nxt_confirm_surrender_in", a.counterpartyName, name, U.money(premium), U.money(tenantRight))
    end
    self:confirm(text, U.text("nxt_btn_surrender"), M.ACTION_SURRENDER, a.id)
end

-- ============================================================================
-- Market
-- ============================================================================
function InGameMenuNXTenancy:listingSummary(row)
    local m = g_nxTenancy
    local l = row.listing
    local market = m:marketRent(row.farmland)
    local first = l.annualRent * U.monthsToNextRentDay(l.schedule, U.currentPeriod()) / 12
    local lines = {
        U.text("nxt_det_listing_title", row.farmland.name, l.landlordName),
        U.text("nxt_det_field", row.farmland.name, U.area(row.area)),
        U.text("nxt_det_cash_rent", U.money(l.annualRent), U.money(l.annualRent / math.max(row.area, 0.01)),
            U.text(C.PAY_SCHEDULE_KEYS[l.schedule])),
    }
    if market > 0 then
        lines[#lines + 1] = U.text("nxt_det_vs_market", math.floor(l.annualRent / market * 100 + 0.5), U.money(market))
    end
    lines[#lines + 1] = U.text("nxt_det_terms", U.months(l.termMonths), U.text(C.PAY_SCHEDULE_KEYS[l.schedule]))
    lines[#lines + 1] = U.text("nxt_det_first_payment", U.money(first))
    lines[#lines + 1] = U.text("nxt_det_listing_expires", U.months(math.max(0, l.expiresMonth - m.monthCounter)))
    lines[#lines + 1] = U.text("nxt_det_listing_rules")
    return lines
end

function InGameMenuNXTenancy:onListingDetails()
    local row = self:selectedRow("market")
    if row ~= nil then info(self:listingSummary(row)) end
end

function InGameMenuNXTenancy:onTakeListing()
    local row = self:selectedRow("market")
    if row == nil then return end
    local lines = self:listingSummary(row)
    lines[#lines + 1] = ""
    lines[#lines + 1] = U.text("nxt_confirm_take")
    self:confirm(table.concat(lines, "\n"), U.text("nxt_btn_take"), M.ACTION_TAKE_LISTING, row.listing.id)
end

-- ============================================================================
-- Settings
-- ============================================================================
local function canEditSettings()
    return g_currentMission:getIsServer() or g_currentMission.isMasterUser == true
end

function InGameMenuNXTenancy:updateSettingsContent()
    local m = g_nxTenancy
    if m == nil then return end
    local function onOff(v) return U.text(v and "nxt_on" or "nxt_off") end

    if self.settingRentYieldValue ~= nil then
        self.settingRentYieldValue:setText(string.format("%.1f%%", m:getSetting("rentYieldPct")))
    end
    if self.settingNoticeValue ~= nil then
        self.settingNoticeValue:setText(U.months(m:getSetting("noticeMonths")))
    end
    if self.settingRiskButton ~= nil then
        self.settingRiskButton:setText(onOff(m:getSetting("tenantRisk")))
    end
    if self.settingContractsButton ~= nil then
        self.settingContractsButton:setText(onOff(m:getSetting("tenantContracts")))
    end
    if self.settingAutoEnableButton ~= nil then
        self.settingAutoEnableButton:setText(onOff(m:getSetting("autoEnableAiWorkers")))
    end
    if self.settingWorkersValue ~= nil then
        self.settingWorkersValue:setText(tostring(m:getSetting("targetWorkerCount")))
    end
end

function InGameMenuNXTenancy:changeSetting(key, value)
    local m = g_nxTenancy
    if m == nil then return end
    if not canEditSettings() then
        InfoDialog.show(U.text("nxt_msg_admin_only"))
        return
    end
    local index
    for i, k in ipairs(M.SETTING_KEYS) do if k == key then index = i end end
    local encoded = value
    if type(value) == "boolean" then encoded = value and 1 or 0 end
    if key == "rentYieldPct" then encoded = math.floor(value * 10 + 0.5) end
    m:requestAction(M.ACTION_SETTING, index, encoded)
    -- show the new value straight away on the host; clients update on sync
    if m.isServer then self:updateSettingsContent() end
end

function InGameMenuNXTenancy:onClickRentYieldDec()
    self:changeSetting("rentYieldPct", math.max(C.RENT_YIELD_MIN_PCT, g_nxTenancy:getSetting("rentYieldPct") - 0.5))
end
function InGameMenuNXTenancy:onClickRentYieldInc()
    self:changeSetting("rentYieldPct", math.min(C.RENT_YIELD_MAX_PCT, g_nxTenancy:getSetting("rentYieldPct") + 0.5))
end

local function stepOption(options, current, dir)
    local idx = 1
    for i, v in ipairs(options) do if v == current then idx = i end end
    idx = U.clamp(idx + dir, 1, #options)
    return options[idx]
end

function InGameMenuNXTenancy:onClickNoticeDec()
    self:changeSetting("noticeMonths", stepOption(C.NOTICE_OPTIONS, g_nxTenancy:getSetting("noticeMonths"), -1))
end
function InGameMenuNXTenancy:onClickNoticeInc()
    self:changeSetting("noticeMonths", stepOption(C.NOTICE_OPTIONS, g_nxTenancy:getSetting("noticeMonths"), 1))
end
function InGameMenuNXTenancy:onClickToggleRisk()
    self:changeSetting("tenantRisk", not g_nxTenancy:getSetting("tenantRisk"))
end
function InGameMenuNXTenancy:onClickToggleContracts()
    self:changeSetting("tenantContracts", not g_nxTenancy:getSetting("tenantContracts"))
end
function InGameMenuNXTenancy:onClickToggleAutoEnable()
    self:changeSetting("autoEnableAiWorkers", not g_nxTenancy:getSetting("autoEnableAiWorkers"))
end
function InGameMenuNXTenancy:onClickIncrementWorkers()
    self:changeSetting("targetWorkerCount", g_nxTenancy:getSetting("targetWorkerCount") + 1)
end
function InGameMenuNXTenancy:onClickDecrementWorkers()
    self:changeSetting("targetWorkerCount", g_nxTenancy:getSetting("targetWorkerCount") - 1)
end
