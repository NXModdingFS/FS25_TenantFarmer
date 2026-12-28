-- ============================================================================
-- TenancyData.lua
-- Plain data records (agreements, letting-market listings, adverts, tender
-- offers) and one schema per record that drives XML save/load AND network
-- streaming, so the two can never drift apart.
-- ============================================================================

NXTenancyData = {}
local D = NXTenancyData

-- type codes: i = int32, f = float32, s = string, b = bool
D.AGREEMENT_SCHEMA = {
    { "id", "i" }, { "direction", "i" }, { "farmlandId", "i" },
    { "landlordFarmId", "i" }, { "tenantFarmId", "i" }, { "counterpartyName", "s" },
    { "archetype", "i" }, { "skill", "f" }, { "reliability", "f" }, { "care", "f" },
    { "rentType", "i" }, { "annualRent", "f" }, { "sharePct", "i" }, { "schedule", "i" },
    { "termMonths", "i" }, { "startMonth", "i" }, { "lastReviewMonth", "i" },
    { "noticeEndMonth", "i" }, { "noticeBy", "i" }, { "noticeReason", "i" },
    { "deposit", "f" }, { "arrears", "f" }, { "arrearsSinceMonth", "i" },
    { "totalPaid", "f" }, { "totalShare", "f" }, { "missedPayments", "i" },
    { "onTimePayments", "i" }, { "relationship", "f" }, { "contractsDone", "i" },
    { "cropFruit", "i" }, { "cropHarvestable", "b" }, { "settledYear", "i" },
    { "lastRevenueRatio", "f" }, { "history", "s" },
}

D.LISTING_SCHEMA = {
    { "id", "i" }, { "farmlandId", "i" }, { "landlordName", "s" }, { "annualRent", "f" },
    { "schedule", "i" }, { "termMonths", "i" }, { "expiresMonth", "i" },
}

D.ADVERT_SCHEMA = {
    { "farmlandId", "i" }, { "landlordFarmId", "i" }, { "startMonth", "i" },
}

D.OFFER_SCHEMA = {
    { "id", "i" }, { "farmlandId", "i" }, { "name", "s" }, { "archetype", "i" },
    { "skill", "f" }, { "reliability", "f" }, { "care", "f" }, { "rentType", "i" },
    { "annualRent", "f" }, { "sharePct", "i" }, { "schedule", "i" }, { "termMonths", "i" },
    { "deposit", "f" }, { "expiresMonth", "i" },
}

local DEFAULTS = { i = 0, f = 0, s = "", b = false }

function D.newRecord(schema)
    local r = {}
    for _, def in ipairs(schema) do
        r[def[1]] = DEFAULTS[def[2]]
    end
    return r
end

function D.newAgreement()
    local a = D.newRecord(D.AGREEMENT_SCHEMA)
    a.noticeEndMonth    = -1
    a.arrearsSinceMonth = -1
    a.settledYear       = -1
    a.lastRevenueRatio  = 1
    a.relationship      = NXTenancyConfig.REL_START
    return a
end

-- ---------------------------------------------------------------------------
-- XML
-- ---------------------------------------------------------------------------
function D.saveRecord(xmlFile, key, schema, r)
    for _, def in ipairs(schema) do
        local name, t = def[1], def[2]
        local v = r[name]
        local path = key .. "#" .. name
        if t == "i" then
            xmlFile:setInt(path, math.floor(v or 0))
        elseif t == "f" then
            xmlFile:setFloat(path, v or 0)
        elseif t == "s" then
            xmlFile:setString(path, v or "")
        elseif t == "b" then
            xmlFile:setBool(path, v == true)
        end
    end
end

function D.loadRecord(xmlFile, key, schema, r)
    for _, def in ipairs(schema) do
        local name, t = def[1], def[2]
        local path = key .. "#" .. name
        local default = r[name]
        if t == "i" then
            r[name] = xmlFile:getInt(path, default)
        elseif t == "f" then
            r[name] = xmlFile:getFloat(path, default)
        elseif t == "s" then
            r[name] = xmlFile:getString(path, default)
        elseif t == "b" then
            r[name] = xmlFile:getBool(path, default)
        end
    end
    return r
end

-- ---------------------------------------------------------------------------
-- Network
-- ---------------------------------------------------------------------------
function D.writeRecord(streamId, schema, r)
    for _, def in ipairs(schema) do
        local name, t = def[1], def[2]
        local v = r[name]
        if t == "i" then
            streamWriteInt32(streamId, math.floor(v or 0))
        elseif t == "f" then
            streamWriteFloat32(streamId, v or 0)
        elseif t == "s" then
            streamWriteString(streamId, v or "")
        elseif t == "b" then
            streamWriteBool(streamId, v == true)
        end
    end
end

function D.readRecord(streamId, schema)
    local r = {}
    for _, def in ipairs(schema) do
        local name, t = def[1], def[2]
        if t == "i" then
            r[name] = streamReadInt32(streamId)
        elseif t == "f" then
            r[name] = streamReadFloat32(streamId)
        elseif t == "s" then
            r[name] = streamReadString(streamId)
        elseif t == "b" then
            r[name] = streamReadBool(streamId)
        end
    end
    return r
end

-- ---------------------------------------------------------------------------
-- Agreement history: short log of dated events, kept as one string
-- ("month|text\n...") so it saves and streams like any other field.
-- ---------------------------------------------------------------------------
D.MAX_HISTORY = 8

function D.addHistory(a, month, text)
    local lines = {}
    for line in string.gmatch(a.history or "", "[^\n]+") do
        lines[#lines + 1] = line
    end
    lines[#lines + 1] = string.format("%d|%s", month, (string.gsub(text, "\n", " ")))
    while #lines > D.MAX_HISTORY do
        table.remove(lines, 1)
    end
    a.history = table.concat(lines, "\n")
end

function D.getHistory(a)
    local out = {}
    for line in string.gmatch(a.history or "", "[^\n]+") do
        local m, t = string.match(line, "^(%-?%d+)|(.*)$")
        if m ~= nil then
            out[#out + 1] = { month = tonumber(m), text = t }
        end
    end
    return out
end
