# NX Tenant Farmer (FS25)

Real agricultural tenancies for **Farming Simulator 25**. Let your land to NPC farmers who actually farm it, or rent land from NPC landlords, under rules modelled on real UK and US farm tenancies.

> **Status: public beta (v0.1.0.0).** Every system has been tested in a headless simulation of the game, and the core features have been seen working in-game. Some parts are still being tuned. **Please back up your savegame** and [send feedback](#beta-feedback).
>
> **[Download the latest release](https://github.com/NXModdingFS/FS25_TenantFarmer/releases)**

---

## Contents
- [Features](#features)
- [How to use it](#how-to-use-it)
- [The tenancy rules](#the-tenancy-rules)
- [Tenant contracts and crews](#tenant-contracts-and-crews)
- [Settings](#settings)
- [Multiplayer](#multiplayer)
- [Savegames](#savegames)
- [Compatibility](#compatibility)
- [Installation](#installation)
- [Testing status](#testing-status)
- [Beta feedback](#beta-feedback)
- [For modders: how it works](#for-modders-how-it-works)
- [Credits](#credits)

---

## Features

### Let your land to NPC tenants
- **Advertise a field.** NPC farmers send **tenders** over the following in-game days, up to five per advert. Each tender stays open for two months.
- **Every applicant is a different farmer.** There are five types: established local farmer, young new entrant, expanding large operator, neighbouring farm and hard-pressed farmer. Each is graded A to D for:
  - **Pays on time** (reliability)
  - **Skill** (yields)
  - **Husbandry** (how well they look after your land)
- **High bidders are riskier.** Aggressive bids often come from weaker tenants, as in real life. Weaker tenants offer a **security deposit**.
- **Three kinds of rent:**
  - **Cash rent:** a fixed amount a year.
  - **Crop share:** you take 33%, 40% or 50% of the crop and pay the same share of seed, fertiliser and sprays. It is settled when the field is harvested. A less scrupulous tenant may under-declare the crop.
  - **Flexible lease:** about 80% of the market cash rent, plus a 30% share of any revenue above an average year.
- **Rent is paid in advance on rent days:** monthly, on the English quarter days (Mar/Jun/Sep/Dec), half-yearly (March and September), or yearly in September after harvest.
- **Arrears are real.** Tenants can miss rent. Once arrears have run for two months you can serve a **two-month notice to pay**; if they pay in time, the notice lapses. A tenant who never pays walks away, and the deposit covers what it can.

### Rent land from NPC landlords
- A **letting market** of NPC fields. New land comes up every March and September, about 30% of NPC land at a time. Each offer has the landlord's own asking rent, term and payment schedule.
- Rent is paid in advance. You **can't sell or sublet** land you rent.

### Rules of a real tenancy
- **Fixed terms** of 1, 3, 5 or 10 years. After that the tenancy continues **year to year**.
- **Open-market rent reviews every three years**, as under UK statute. Rents can go down as well as up.
- **Notice** must be served in time and **must expire on a term date** (an anniversary of the start). The notice period is set in Settings (6 to 24 months).
- **Surrender by agreement:** you can end a tenancy early by paying a surrender premium.
- **End-of-tenancy accounting:**
  - **Deposit** refunded after deductions.
  - **Arrears** recovered from the deposit, or written off.
  - **Dilapidations:** the outgoing tenant pays for poor husbandry.
  - **Tenant right:** the landlord pays for a growing crop left in the ground. This works both ways, so you are paid for your crop when you leave a rented field.
- NPCs make decisions too:
  - Tenants may not renew at the end of a term.
  - Tenants may serve notice after a big rent rise.
  - NPC landlords may take their land back.

### Tenant contracts
- Tenants **post real base-game field contracts** on the land they rent from you when they need help. Weaker farmers ask more often.
- They pay **5 to 25% over the going rate**, more when they get on well with you.
- Doing the job builds the **relationship**. A better relationship means more reliable rent and friendlier rent reviews. Failing a contract you took on their land hurts it.

### Tenant crews (no other mod needed)
- If you don't take a contract on let land, the tenant **brings in their own crew**. You get first refusal: 6 in-game hours for jobs the tenant asked you to do, and 2 hours for other contracts.
- When nothing is open, the tenant **organises the next job themselves**, so you can watch your let land being farmed through the seasons:
  - They plan an ordinary arable crop for a bare field.
  - They work in stubble or a cover crop before sowing.
- Crews use the contract's own vehicles. These are moved to the field and hitched, and a helper drives them. Fuel, seed, fertiliser and sprays are topped up, and harvesters are emptied.
- **Robust:**
  - Stuck or lost rigs are recovered and returned to the field.
  - Stalled jobs are restarted.
  - Contracts stuck in "preparing" are finished off.
  - After loading a save, jobs restart fresh.
  - Every stop is logged with the game's own reason.
- The crew farm **never earns or spends money**, so nothing can leak into your farm.

### Everything else
- **Tenant Farmer menu page** with five tabs: My Land, Tenders, Tenancies, Land to Let and Settings. It has full details dialogs and sortable columns.
- **Field info HUD:** landlord, tenant, rent and notice for any field under a tenancy.
- **Map safety:**
  - You can't sell land you rent.
  - Nobody can buy land that is let.
  - Let land is always held by the NPC tenant. Ownership is checked and repaired automatically.
- **Finance stats:** Rent Paid, Rent Received and Tenancy Settlements show as their own lines.
- **Market rents** are based half on land value (3% a year by default, adjustable) and half on what the land can earn (about a third of typical crop revenue). A regional rent index drifts each year.

---

## How to use it

Open the in-game menu and go to the **Tenant Farmer** page.

| Tab | What it's for |
|---|---|
| **My Land** | Land you own, whether in hand, advertised or let. **Advertise to Let** / **Withdraw Advert**, plus **Details** for land value and market rent. |
| **Tenders** | Applicants for land you've advertised. Compare rent type, offer, term, deposit and grades, then **Accept** or **Decline**. **Details** shows the full profile. |
| **Tenancies** | Top: land you rent from NPCs. Bottom: land you let to NPCs. Shows rent, next rent day, term left, arrears, notice and crew progress. **Details**, **Serve Notice** and **Negotiate Surrender** are here. |
| **Land to Let** | The NPC letting market. **Take Tenancy** pays the first rent in advance. |
| **Settings** | Rent level, notice period, tenant arrears, tenant contracts and tenant crews. |

Double-click any row for details.

---

## The tenancy rules

| Rule | Default | Based on |
|---|---|---|
| Market rent | 50% land value × 3%/yr + 50% × ⅓ of typical crop revenue | USDA NASS 2025 (cash rent ≈ 2.8% of land value); rent ≈ ⅓ of gross |
| Rent review | Every 36 months, open market | UK AHA 1986 / ATA 1995 |
| Notice | 12 months, ending on a term date | UK FBT and AHA notice rules |
| Notice to pay arrears | 2 months | AHA "Case D" |
| Tenant walks away | After 6 months in arrears | — |
| Crop share | 33 / 40 / 50% landlord share, inputs split the same way | US Plains (⅓) and Corn Belt (50/50) practice |
| Flexible lease | 80% base rent + 30% of revenue above average | US flex cash leases |
| Deposit | 3 months' rent for weaker tenants | — |
| Surrender premium | Greater of ½ a year's rent or 40% of the rent left in the term | — |
| Tenant right | Expected crop value × (25% + 50% × growth progress) | UK tenant-right valuations |
| Dilapidations | (0.75 − husbandry) × 1.5 × annual rent | — |

Every number lives in [`core/TenancyConfig.lua`](core/TenancyConfig.lua).

---

## Tenant contracts and crews

1. **The tenant asks for help.** Each in-game day a tenant may post a contract on their field. Weaker farmers ask more often. The contract appears in the normal **Contracts** screen with a premium on the pay. You get a notification.
2. **First refusal.** If you don't take it, the tenant's crew takes it after the grace period.
3. **Own work.** When no contract is open, the tenant creates the next job for their crew and starts it at once, so it never competes with you. This includes planning a crop for a bare field and working in stubble or cover crops. It never puts a grown crop onto a field.
4. **Watch it happen.** The Tenancies tab shows `Crew: Harvest 42%` and so on.

Only work **you** do counts towards the relationship. The tenant's own crew earns you nothing.

---

## Settings

| Setting | Default |
|---|---|
| Rent level (% of land value a year) | 3.0% (1.5–6.0%) |
| Notice period | 12 months (6 / 12 / 18 / 24) |
| Tenants can fall into arrears | On |
| Tenants ask you for help (field contracts) | On |
| Tenants bring in their own crews to work let land | On |
| Tenant crews working at once | 3 (1–10) |

In multiplayer only the host or an admin can change settings.

---

## Multiplayer

The mod is server-authoritative:
- Clients send requests, and the server checks them against the player's farm before acting.
- A full state sync is sent when a player joins and after every change.
- Land ownership changes and per-farm notifications are networked.
- Tenant contracts are real base-game missions, so they sync through the game itself.

In multiplayer the "Tenant Farmers" crew farm is visible in the farm list. Leave it alone.

---

## Savegames

- Data is stored in `nxTenantFarmer.xml` in the savegame folder.
- **Saves from v0.0.0.1 convert automatically:**
  - Old monthly leases become cash tenancies paid monthly.
  - Old rent-outs become cash tenancies with an established tenant.
- In single-player the game normally merges extra farms into yours when a save loads. The mod skips that merge when the only extra farm is the tenant crew farm. Saves converted from multiplayer still merge as normal.

---

## Compatibility

- **Working Neighbor On Field / Neighbors On The Fields is not needed.** Tenant crews replace it. It isn't integrated, so running both means two neighbour systems working the map.
- **FS25_FarmKit Neighbours:** can run alongside. Its neighbours work open contracts on NPC land, which can include let land after your first refusal.
- **Contract mods** such as BetterContracts or ContractBoost should work. Tenant contracts are ordinary missions, and the premium is applied through `getReward`.
- Mods that change farmland ownership on let land will be corrected by the ownership check.

---

## Installation

Download `FS25_NXTenantFarmer.zip` from [Releases](https://github.com/NXModdingFS/FS25_TenantFarmer/releases). Copy it, without unzipping, into your mods folder (`Documents/My Games/FarmingSimulator2025/mods`, or your mod collection folder) and enable it in the savegame's mod list.

To build the zip from this repo, zip the **contents** of the repository root, with `modDesc.xml` at the top level of the zip. Leave out `README.md` and `.git`.

---

## Testing status

| Area | Status |
|---|---|
| Letting, tenders, rent days, arrears, notices, reviews, settlements, save/load, migration, MP stream format | Simulation-tested (20 simulated years, 60+ checks) |
| Tenant contract generation, premium, completion | Simulation-tested; generation seen working in-game |
| Crew farm creation, own-work planning, ownership repair | Seen working in-game |
| Crews completing whole jobs | Being tuned in-game: the crew log lines show progress |
| GUI layout | In-game; layout fixes ongoing |

Useful log lines (search `log.txt` for `[TenantFarmer]`):
- `tenant crews use farm 'Tenant Farmers' (id N)`
- `tenant crews idle | field X: …` explains why each let field has no crew right now.
- `tenant crew field X: no job possible (…) [Harvest:n/a Sow:gen-nil …]` shows what the game said for each contract type.
- `tenant crew on field X finished (reason, N% done)` / `helper stopped: <AI message>`

---

## Beta feedback

Please open an [issue](https://github.com/NXModdingFS/FS25_TenantFarmer/issues) with:
1. **What happened, and what you expected.**
2. **Your `log.txt`** (from `Documents/My Games/FarmingSimulator2025/`), or at least every line containing `[TenantFarmer]`.
3. **Single-player or multiplayer**, and your other mods if you think they're involved.

The most useful feedback right now:
- **Crews:** do tenant crews turn up on let land and work the whole field?
- **Economics:** do rents, tender offers, crop shares and deposits feel realistic on your map?
- **Tenants:** do arrears, notices and rent reviews happen too often or too rarely?
- **Menus:** anything overlapping, cut off or unclear.
- **Multiplayer:** any desync, or clients seeing different tenancies.

### Known issues
- English only.
- Multiplayer has only been tested in simulation, not on a dedicated server.
- Tenant crews are still being tuned. Some jobs may stop early; the log explains why.
- Some menu text may be cut off at certain resolutions.

---

## For modders: how it works

```
NXTenantSystem.lua              bootstrap, menu page, save/load hooks
core/TenancyConfig.lua          every tunable number
core/TenancyUtil.lua            text, money, calendar, crops, crop values
core/TenancyData.lua            record schemas -> XML + network from one definition
core/TenancyHooks.lua           map buy/sell guards, field info HUD
core/MoneyTypeExtension.lua     money types
core/FinanceStatsExtension.lua  finance rows
scripts/TenancyManager.lua      the simulation (server-authoritative)
scripts/TenancyContracts.lua    tenant-requested contracts, reward premium, completion
scripts/TenancyCrews.lua        tenant crews (hidden farm, rigging, helper, recovery)
scripts/TenancyEvents.lua       action / sync / ownership / notify events
gui/                            menu page (XML layout + Lua frame) and profiles
languages/l10n_en.xml           all text
```

Key techniques:
- **Contracts on a chosen field:** briefly point `g_fieldManager.getFieldForMission` at the field, call the mission type's own `tryGenerateMission()`, then `g_missionManager:registerMission()`. The per-type and global contract limits are lifted for that one call, and the contract is validated straight away with `updateMissions(0)`.
- **Completion:** `g_messageCenter:subscribe(MissionFinishedEvent, …)`.
- **Mission objects:** only plain fields are read from outside a mission's lifecycle. Getters like `getCompletion()` drive internal state.
- **The premium** is keyed by farmland, since one contract fits per field. It is synced through the mod's own event, leaving the game's mission network streams untouched.

---

## Credits

**NX Modding.**

Research and inspiration, with techniques studied but no code copied:
- *Neighbors On The Fields* (Huxinator): neighbour farm, contract generation, field preparation, crew recovery.
- *FS25_FieldsOfStories*, *FarmPulse*, *FS25_BetterContracts* (Mmtrx) and *FS25_ContractBoost*: contract creation and reward patterns.
- Real-world tenancy practice: UK Agricultural Holdings Act 1986, Agricultural Tenancies Act 1995, Defra farm rent statistics, USDA NASS 2025 land values and cash rents, and Iowa State and Mississippi State extension guidance on crop-share and flexible leases.
