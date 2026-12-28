-- ============================================================================
-- NX Tenant Farmer - bootstrap
-- ============================================================================

NXTenantFarmer = {}
NXTenantFarmer.dir     = g_currentModDirectory
NXTenantFarmer.modName = g_currentModName
NXTenantFarmer.guiReady = false

source(NXTenantFarmer.dir .. "core/TenancyConfig.lua")
source(NXTenantFarmer.dir .. "core/TenancyUtil.lua")
source(NXTenantFarmer.dir .. "core/TenancyData.lua")
source(NXTenantFarmer.dir .. "core/MoneyTypeExtension.lua")
source(NXTenantFarmer.dir .. "core/FinanceStatsExtension.lua")
source(NXTenantFarmer.dir .. "scripts/TenancyManager.lua")
source(NXTenantFarmer.dir .. "scripts/TenancyContracts.lua")
source(NXTenantFarmer.dir .. "scripts/TenancyEvents.lua")
source(NXTenantFarmer.dir .. "core/TenancyHooks.lua")
source(NXTenantFarmer.dir .. "scripts/TenancyCrews.lua")
source(NXTenantFarmer.dir .. "gui/InGameMenuNXTenantFarmer.lua")

NXTenantFarmer.SAVE_FILE = "nxTenantFarmer.xml"

-- One manager per savegame session (created lazily so whichever of
-- loadMap / loadItemsFinished runs first gets it)
function NXTenantFarmer.ensureManager()
    if g_nxTenancy == nil and g_currentMission ~= nil then
        g_nxTenancy = NXTenancyManager.new()
    end
    return g_nxTenancy
end

function NXTenantFarmer:loadMap()
    NXTenancyUtil.resetCaches()
    NXTenantFarmer.ensureManager()
    NXTenantFarmer.setupGui()
    NXTenancyManager.installRewardHooks()
    NXTenancyCrews.reset()
end

function NXTenantFarmer:deleteMap()
    if g_nxTenancy ~= nil then
        g_nxTenancy:delete()
        g_nxTenancy = nil
    end
    NXTenancyCrews.reset()
    NXTenancyUtil.resetCaches()
end

function NXTenantFarmer:update(dt)
    if g_nxTenancy ~= nil then
        g_nxTenancy:update(dt)
        NXTenancyCrews.update(dt)
    end
end

-- ---------------------------------------------------------------------------
-- GUI: one menu page, added to the in-game menu once per game launch
-- ---------------------------------------------------------------------------
function NXTenantFarmer.setupGui()
    if NXTenantFarmer.guiReady then
        if NXTenantFarmer.frame ~= nil and g_nxTenancy ~= nil then
            NXTenantFarmer.frame:bindManager(g_nxTenancy)
        end
        return
    end
    g_gui:loadProfiles(NXTenantFarmer.dir .. "gui/guiProfiles_NXTenantFarmer.xml")
    local frame = InGameMenuNXTenancy.new(g_i18n, g_messageCenter)
    g_gui:loadGui(NXTenantFarmer.dir .. "gui/InGameMenuNXTenantFarmer.xml", "ingameMenuNXTenantFarmer", frame, true)
    NXTenantFarmer.addInGameMenuPage(frame, "ingameMenuNXTenantFarmer", { 0, 0, 1024, 1024 }, 9)
    frame:initialize()
    NXTenantFarmer.frame = frame
    NXTenantFarmer.guiReady = true
end

function NXTenantFarmer.addInGameMenuPage(frame, pageName, uvs, position)
    local inGameMenu = g_gui.screenControllers[InGameMenu]
    inGameMenu.controlIDs[pageName] = nil
    inGameMenu[pageName] = frame
    inGameMenu.pagingElement:addElement(frame)
    inGameMenu:exposeControlsAsFields(pageName)

    local function moveTo(list, matches)
        for i = 1, #list do
            if matches(list[i]) then
                local item = table.remove(list, i)
                table.insert(list, math.min(position, #list + 1), item)
                return
            end
        end
    end
    moveTo(inGameMenu.pagingElement.elements, function(e) return e == frame end)
    moveTo(inGameMenu.pagingElement.pages, function(p) return p.element == frame end)
    inGameMenu.pagingElement:updateAbsolutePosition()
    inGameMenu.pagingElement:updatePageMapping()

    inGameMenu:registerPage(frame, position, function() return true end)
    inGameMenu:addPageTab(frame, Utils.getFilename("images/menuIcon.dds", NXTenantFarmer.dir), GuiUtils.getUVs(uvs))
    moveTo(inGameMenu.pageFrames, function(f) return f == frame end)
    inGameMenu:rebuildTabList()
end

-- ---------------------------------------------------------------------------
-- Savegame (server only; clients receive the state over the network)
-- ---------------------------------------------------------------------------
local function savePath()
    local mi = g_currentMission ~= nil and g_currentMission.missionInfo or nil
    if mi == nil or mi.savegameDirectory == nil then return nil end
    return mi.savegameDirectory .. "/" .. NXTenantFarmer.SAVE_FILE
end

FSCareerMissionInfo.saveToXMLFile = Utils.appendedFunction(FSCareerMissionInfo.saveToXMLFile, function()
    if g_nxTenancy == nil or not g_nxTenancy.isServer then return end
    local path = savePath()
    if path ~= nil then
        local ok, err = pcall(g_nxTenancy.saveToXMLFile, g_nxTenancy, path)
        if not ok then NXTenancyUtil.log("save failed: %s", tostring(err)) end
    end
end)

Mission00.loadItemsFinished = Utils.appendedFunction(Mission00.loadItemsFinished, function()
    local m = NXTenantFarmer.ensureManager()
    if m == nil or not m.isServer then return end
    local path = savePath()
    if path ~= nil then
        local ok, err = pcall(m.loadFromXMLFile, m, path)
        if not ok then NXTenancyUtil.log("load failed: %s", tostring(err)) end
    end
    m:markDirty()
end)

addModEventListener(NXTenantFarmer)
