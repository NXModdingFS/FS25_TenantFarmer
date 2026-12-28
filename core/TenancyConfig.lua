-- ============================================================================
-- TenancyConfig.lua
-- Every tunable number of the tenancy simulation lives here, with the
-- real-world practice it is modelled on.
--
-- Calendar: FS25 period 1 = March. Rent days follow the English quarter days
-- (Lady Day 25 Mar, Midsummer 24 Jun, Michaelmas 29 Sep, Christmas 25 Dec)
-- and the US habit of a spring/autumn split.
-- ============================================================================

NXTenancyConfig = {}
local C = NXTenancyConfig

C.VERSION = 2   -- savegame format version

-- ---------------------------------------------------------------------------
-- Direction of an agreement, seen from the player
-- ---------------------------------------------------------------------------
C.DIR_IN  = 1   -- the player is the TENANT (rents land from an NPC landlord)
C.DIR_OUT = 2   -- the player is the LANDLORD (lets land to an NPC tenant)

-- ---------------------------------------------------------------------------
-- Rent types
-- ---------------------------------------------------------------------------
C.RENT_CASH       = 1   -- fixed cash rent per year
C.RENT_CROP_SHARE = 2   -- landlord takes a share of the crop, shares input costs
C.RENT_FLEX       = 3   -- reduced base cash rent + bonus in good years

C.RENT_TYPE_KEYS = {
    [C.RENT_CASH]       = "nxt_rent_cash",
    [C.RENT_CROP_SHARE] = "nxt_rent_share",
    [C.RENT_FLEX]       = "nxt_rent_flex",
}

-- ---------------------------------------------------------------------------
-- Payment schedules. Rent is paid IN ADVANCE on each rent day and covers the
-- months up to the next rent day.
-- ---------------------------------------------------------------------------
C.PAY_MONTHLY     = 1
C.PAY_QUARTERLY   = 2   -- English quarter days
C.PAY_HALF_YEARLY = 3   -- Lady Day + Michaelmas (most common UK FBT practice)
C.PAY_ANNUAL      = 4   -- Michaelmas, after harvest

C.PAY_SCHEDULE_KEYS = {
    [C.PAY_MONTHLY]     = "nxt_pay_monthly",
    [C.PAY_QUARTERLY]   = "nxt_pay_quarterly",
    [C.PAY_HALF_YEARLY] = "nxt_pay_half_yearly",
    [C.PAY_ANNUAL]      = "nxt_pay_annual",
}

-- Which FS periods are rent days for each schedule (period 1 = March)
C.RENT_DAYS = {
    [C.PAY_MONTHLY]     = { [1]=true,[2]=true,[3]=true,[4]=true,[5]=true,[6]=true,
                            [7]=true,[8]=true,[9]=true,[10]=true,[11]=true,[12]=true },
    [C.PAY_QUARTERLY]   = { [1]=true, [4]=true, [7]=true, [10]=true },
    [C.PAY_HALF_YEARLY] = { [1]=true, [7]=true },
    [C.PAY_ANNUAL]      = { [7]=true },
}

-- ---------------------------------------------------------------------------
-- Market rent
-- Real cash rents sit at roughly 2.5-4 % of land value per year (USDA NASS
-- 2025: 2.8 % nationally) and roughly a third of gross crop revenue. FS land
-- prices and crop prices do not agree with each other the way they do in
-- reality, so the market rent blends both anchors.
-- ---------------------------------------------------------------------------
C.DEFAULT_RENT_YIELD_PCT   = 3.0    -- % of land value per year (setting)
C.RENT_YIELD_MIN_PCT       = 1.5
C.RENT_YIELD_MAX_PCT       = 6.0
C.RENT_SHARE_OF_GROSS      = 0.33   -- rent as share of typical gross revenue
C.LAND_VALUE_WEIGHT        = 0.5    -- blend weight of the land-value anchor
C.REFERENCE_FILLTYPE       = "WHEAT"
C.FALLBACK_LITER_PER_SQM   = 0.85
C.FALLBACK_PRICE_PER_LITER = 0.30

-- Yearly drift of the regional rent level (rent index), applied at Lady Day
C.RENT_INDEX_DRIFT_MIN = -0.02
C.RENT_INDEX_DRIFT_MAX =  0.05

-- Open-market rent review cycle (ATA 1995 / AHA 1986: every 3 years)
C.RENT_REVIEW_MONTHS = 36

-- ---------------------------------------------------------------------------
-- Crop share / flex
-- ---------------------------------------------------------------------------
C.SHARE_OPTIONS           = { 33, 40, 50 }  -- landlord share % (1/3 Plains, 50/50 Corn Belt)
C.INPUT_COST_SHARE_OF_GROSS = 0.30          -- seed+fert+chem as share of gross; split like the crop
C.FLEX_BASE_FACTOR        = 0.80            -- base cash = 80 % of market rent
C.FLEX_BONUS_RATE         = 0.30            -- 30 % of revenue above the expected level
C.WEATHER_FACTOR_MIN      = 0.80            -- season-to-season yield variation
C.WEATHER_FACTOR_MAX      = 1.12

-- ---------------------------------------------------------------------------
-- Terms (months). 0 = year-to-year periodic tenancy.
-- New English FBTs average ~3 years (Rock Review 2022); US leases are often
-- 1 year, automatically renewing.
-- ---------------------------------------------------------------------------
C.TERM_OPTIONS = { 12, 36, 60, 120 }
C.TERM_WEIGHTS = { 25, 40, 25, 10 }

-- ---------------------------------------------------------------------------
-- Notice
-- ---------------------------------------------------------------------------
C.DEFAULT_NOTICE_MONTHS  = 12   -- FBT >2 yrs: 12-24 months; AHA: 12 months
C.NOTICE_OPTIONS         = { 6, 12, 18, 24 }
C.ARREARS_NOTICE_MONTHS  = 2    -- AHA Case D: notice to pay within two months
C.ARREARS_BREACH_MONTHS  = 2    -- arrears outstanding this long = breach
C.ARREARS_ABANDON_MONTHS = 6    -- tenant walks away after this long in arrears

-- ---------------------------------------------------------------------------
-- End-of-tenancy accounting
-- ---------------------------------------------------------------------------
C.TENANT_RIGHT_BASE        = 0.25   -- tenant right for growing crop: share of
C.TENANT_RIGHT_GROWTH      = 0.50   -- expected value = base + growth * fraction
C.DILAPIDATION_CARE_LEVEL  = 0.75   -- husbandry below this costs dilapidations
C.DILAPIDATION_RENT_FACTOR = 1.5    -- (0.75 - care) * this * annual rent
C.SURRENDER_MIN_YEARS      = 0.5    -- surrender premium: at least half a year's rent
C.SURRENDER_REMAINING_PART = 0.4    -- or 40 % of the rent left in the term
C.DEPOSIT_MONTHS           = 3      -- security deposit for weaker tenants

-- ---------------------------------------------------------------------------
-- Letting process
-- ---------------------------------------------------------------------------
C.APPLICANT_CHANCE_PER_HOUR = 0.05  -- per advert, per in-game hour
C.MAX_OFFERS_PER_ADVERT     = 5
C.OFFER_VALID_MONTHS        = 2
C.LISTING_CHANCE            = 0.30  -- share of NPC farmland on the letting market
C.LISTING_VALID_MONTHS      = 6
C.LISTING_REFRESH_PERIODS   = { [1]=true, [7]=true }  -- Lady Day and Michaelmas

-- ---------------------------------------------------------------------------
-- Relationship (0-100)
-- ---------------------------------------------------------------------------
C.REL_START            = 60
C.REL_CONTRACT_DONE    = 6
C.REL_ON_TIME_PAYMENT  = 1
C.REL_ARREARS_CHASE    = -4
C.REL_RENT_RISE        = -5
C.REL_YEARLY_GOODWILL  = 2

-- ---------------------------------------------------------------------------
-- NPC behaviour
-- ---------------------------------------------------------------------------
C.TENANT_LEAVES_AT_TERM_END    = 0.15   -- chance the tenant does not renew
C.TENANT_LEAVES_PERIODIC_YEAR  = 0.05
C.LANDLORD_ENDS_PERIODIC_YEAR  = 0.08   -- NPC landlord takes the land back
C.HARDSHIP_REVENUE_RATIO       = 0.85   -- poor harvest below this ratio
C.HARDSHIP_PENALTY             = 0.15   -- reduces chance of paying on time

-- ---------------------------------------------------------------------------
-- Applicant names (generic, not real people)
-- ---------------------------------------------------------------------------
C.FIRST_NAMES = {
    "Tom", "James", "Sarah", "David", "Emma", "Robert", "Kate", "William",
    "Hannah", "George", "Lucy", "Henry", "Claire", "Peter", "Megan", "Daniel",
    "Anna", "Michael", "Rachel", "Owen", "Grace", "Samuel", "Joanna", "Mark",
}
C.LAST_NAMES = {
    "Ashworth", "Brook", "Carver", "Dale", "Ellison", "Fairbairn", "Greaves",
    "Hartley", "Ingram", "Jessop", "Kirkby", "Lister", "Marsden", "Norcliffe",
    "Oldfield", "Pennock", "Quarmby", "Ridley", "Sowerby", "Thwaite",
    "Underwood", "Varley", "Whitaker", "Yeadon",
}
C.FARM_SUFFIXES = { "Farms", "& Sons", "Agriculture", "Partners", "Estates" }

-- Applicant archetypes: realistic tenant profiles
-- skill    = yield factor relative to an average farmer
-- reliab   = chance of paying each instalment on time
-- care     = standard of husbandry (affects dilapidations at hand-back)
-- bid      = rent bid relative to market (high bidders default more often)
C.ARCHETYPES = {
    { key = "nxt_arch_established", weight = 30, skill = {0.98, 1.10}, reliab = {0.92, 0.99}, care = {0.80, 1.00}, bid = {0.92, 1.02} },
    { key = "nxt_arch_young",       weight = 25, skill = {0.90, 1.05}, reliab = {0.80, 0.93}, care = {0.70, 0.95}, bid = {1.00, 1.12} },
    { key = "nxt_arch_expanding",   weight = 20, skill = {0.95, 1.12}, reliab = {0.78, 0.92}, care = {0.65, 0.90}, bid = {1.05, 1.18} },
    { key = "nxt_arch_neighbour",   weight = 15, skill = {0.92, 1.05}, reliab = {0.88, 0.97}, care = {0.75, 0.95}, bid = {0.95, 1.05} },
    { key = "nxt_arch_struggling",  weight = 10, skill = {0.80, 0.95}, reliab = {0.65, 0.82}, care = {0.45, 0.75}, bid = {1.02, 1.15} },
}

C.RENT_TYPE_WEIGHTS = { [1] = 60, [2] = 25, [3] = 15 }
C.SCHEDULE_WEIGHTS  = { [1] = 20, [2] = 20, [3] = 45, [4] = 15 }

-- ---------------------------------------------------------------------------
-- Timers (real-time ms)
-- ---------------------------------------------------------------------------
C.CONTRACT_POLL_MS = 3000
C.SYNC_THROTTLE_MS = 500
