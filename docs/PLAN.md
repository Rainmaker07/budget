# Tides — product plan

A native iOS 27 budget app with a heavy Apple / Liquid Glass aesthetic,
built for couples sharing one budget.

## Decisions

| Topic | Decision |
|---|---|
| Platform | Native iOS 27 only, SwiftUI, Liquid Glass APIs |
| Data | Core Data + CloudKit (`NSPersistentCloudKitContainer`): built-in sharing for couples. SwiftData can't share between iCloud users yet. |
| Install | Xcode on your Mac; CI builds and screenshots on GitHub macOS runners |
| Currency | Euro base, every account and transaction can use any currency |
| Budgeting | Both modes: **Limits** (cap per category, "safe to spend") and **Every Euro** (zero-based, "ready to assign") |
| Sharing | One household budget shared via iCloud; who paid, personal categories, splits |
| Import | Manual entry now. Bank import later via EU open banking (needs a small backend). |
| Market data | EODHD free plan, ~15-minute delayed quotes during Xetra hours (v0.3.1) |
| Versioning | Every release bumps the version shown in the app, CHANGELOG and README, and gets a git tag |

## Category tree

Three levels: **kind → category → subcategory**. Transactions are filed
under subcategories and roll up.

- **Income** – Salary, Side income, Other income
- **Expenses** – Home, Food, Transport, Health, Shopping, Fun, Travel, Personal, Other
- **Savings** – Emergency fund, Travel fund, Big purchases
- **Investments** – Pension, ETF portfolio
- **Debts** – Car loan, Credit card, Student loan

Savings, investment and debt categories are linked to accounts with
balances. Money moved there is a transfer, not spending.

## Feature list

- Categories for income, expenses, debts, investments and savings with subcategories
- Goals (save by a date, emergency fund, pay off a debt, net worth milestone)
- Budgets per category per month, with optional rollover
- Fast transaction input (Quick Add), multi-currency
- Monthly net worth tracking, history and trends
- Monthly and yearly budget tracking, history and trends
- Year overview
- Where money comes from / where money goes
- Trends and changes (month-over-month, year-over-year, biggest movers)
- Ways to improve (rule-based insights, on device)
- Savings trends, investment trends (contributions vs. growth)
- Debt payoff schedule (avalanche / snowball / custom, extra payment slider)
- Cash flow report

## Multi-currency

- Each transaction stores the **original amount and currency** (e.g. £42.10)
  and the **base amount** in euro (e.g. €49.38), which budgets and reports use.
- Abroad, you enter what your bank charged; Tide shows the implied rate.
- Later: European Central Bank daily reference rates as a suggestion.

## Roadmap

### ✅ v0.1.0 — Foundation
Project, CI, data model, glass design system, Home, Quick Add, basic Activity.

### ✅ v0.1.1 — Editing, places & settings
Settings; category management; transaction detail + editor; Revolut-style
transaction list; places with suggestions, auto-category, totals, logos,
rename/merge; number pad on tap; unbudgeted-spending fix; version in app.

### ✅ v0.2.0 — Budgeting
Plan tab with monthly budgets per category (copy last month / average,
rollover), Every Euro mode in full, goals create/edit with monthly targets,
recurring items (auto or confirm) with upcoming bills in safe to spend,
Activity filters by category/account/amount, ECB exchange rate suggestions.
(Net worth milestone goals move to v0.3, where accounts and balances arrive.)

### ✅ v0.3.0 — Wealth, accounts & your data
Accounts and cards as transaction sources (defaults per person, debit cards
on their account, transfers, interest/principal on debt payments), net
worth with history and milestone goals, month-end check-in, savings rate,
debt payoff planner, split by category, this-month-vs-before comparison,
export (backup, CSV, weekly automatic backup) and import (restore replace or
merge, bank CSV), countries on transactions, quick changes on transactions,
full month history, more currencies (INR, recents, search), remembered
date, cents-first entry, button and tab bar fixes.

### ✅ v0.3.1 — Investments, logos & polish
Holdings with EODHD prices (Xetra hours, hourly on the free plan, daily
closes, stale badges, request budget), Trading 212 import, positions,
realized gains, dividends as investment income; automatic brand logos via
logo.dev; Settings → Connections; account owners; floating Add pill; glass
form screens; on-device encryption.

### ✅ v0.4.0 — Reports, investments fixes & polish
(Includes what was planned as v0.3.2.) More contrast for accent text in
light mode, transparent automatic logos, menus anchored to their row, cash
in investment accounts, returns based on deposits (no double-counted
dividends), sold positions as a bar chart, investment income kept inside the
investment account.

**Calendar** with Spent | Upcoming (daily spending heat map; recurring bills
and income due, 12 months ahead), **spending breakdowns** (bar/donut, drill
down, group by category/place/person/account/country, compare periods),
**trips** (auto-detected from foreign spending, world map, % of world,
trips and countries), year overview, monthly/yearly budget history, where money comes from and
goes (flow chart), cash flow report with forecast, trends and biggest
movers, ways to improve, CSV/PDF export.

### ✅ v0.4.1 — Bulk edit, Revolut import & reinstall reminder
Select many transactions to edit or delete, Revolut statement import with
account matching ("names in bank exports"), remove unused places, and a
reminder before a free-account install expires.

### ✅ v0.4.2 — Fix
Tapping a transaction in Activity opens it again.

### ✅ v0.4.3 — Faster, Add moves to the top
Add button at the top left of Home and Activity (no floating pill), quicker
response to touches, lighter Activity and Reports.

### ✅ v0.4.4 — Smoother
Still background, quicker month switching (cached history), one update per
burst of changes, Wealth and Home comparison cached.

### ✅ v0.4.5 — Exchanges, logo crop & category comparison
Currency exchanges (Quick Add, type change, Revolut import), Revolut Started
Date, spent vs. received at places, logo zoom and crop, this month vs.
before by category with transactions, round + button.

### ✅ v0.4.6 — Category pages, RevPoints, trips & precious metals
Budget tiles open a category page, RevPoints with suggestions and
redemptions, trip pages with original prices, precious metals in Wealth.

### ✅ v0.4.7 — Counting, reimbursements & investment charts
Counts in budgets (fully, partly, not at all, to be reimbursed), settling
refunds with suggestions, category for all at a place, investment chart with
time frames, value/profit and IRR, dividend calendar, cash correction.

### ✅ v0.4.8 — Faster
One-pass investment history with instant time frames, saved calculations
(monthly totals, investment history), logo image cache, Settings → Storage
with Clear cache, whole-tile taps, logo contrast per mode.

### ✅ v0.4.9 — Trips, RevPoints rates & subscriptions
Merge, add, edit, split and hide trips, earlier bookings (flights, hotels),
7-day gap; recent countries first; RevPoints with decimals, rates per
account, person and place, Recalculate; Subscriptions in Plan (found in
charges, places like Apple separated, renewal and end dates, reminders).

### ✅ v0.5 — Apple extras
Control Center buttons (Add transaction, Scan receipt), Face ID lock, seven
extra app icons, month-by-month investment profit/loss, receipt scanning
(on-device text recognition, photo kept with the transaction), Tide's own
category symbols and new starter categories.

### ✅ v0.5.1 — Fix
RevPoints rate editor stays open while typing.

### ✅ v0.5.2 — Sparkasse import & tappable cards
Sparkasse CSV import (IBAN matching, transfers, fees, duplicates, mandates),
goal page, every summary card opens its details, Control Center symbol.

### ✅ v0.5.3 — Faster
Close-then-save pickers, month-scoped recalculation, cached trips,
subscriptions, places and Activity, prefetching, lighter launch and drawing,
timing tests on CI.

### ✅ v0.5.4 — Fill in RevPoints
Missing points from a date at each purchase's rate; Bulk Edit from rate;
transfers without a payer.

### ✅ v0.5.5 — RevPoints like Revolut
Points cut to two decimals (with a one-time fix), one-tap "Use" button,
keyboard opens in Original price, glasses symbol.

### ✅ v0.5.6 — Rewards, RevPoints for each of you & tap-through reports
RevPoints per person (who paid, Not assigned, redemptions per person),
Rewards (Amazon, Apple Store Online, your own shops), shop pages, place rates
per person, tappable reports and charts, swipe through months, merge
accounts, Activity time frame filter, steadier ⋯ menus.

### ✅ v0.5.7 — Paid by someone else
Payments by people outside the household (a parent paying the car loan, a
gift into savings or investments): they change the account they went to but
aren't your spending, income or cash flow. Names in Settings, "Paid by
others" on accounts and in Activity.

### ✅ v0.5.8 — Income by month & verified transactions
Income cards (received, expected, last six months) on Home, Plan, Wealth and
Reports; a data entry phase setting that adds a verified checkmark to every
transaction (cleared when amount, date, account or place change), with an
Unverified filter and bulk Verify.

### ✅ v0.5.9 — Planned income, Income report & net worth ahead
Income budgets in Plan (suggested from recurring income; in Every Euro,
planned income still to come counts toward ready to assign until the month
ends), an Income report with a summary per month, a net worth projection
from past income and spending; the 0.5.8 income cards removed.

### ✅ v0.5.10 — Pockets & comdirect import
Pockets inside accounts (balances, moves between pockets with a warning
below zero, tags on transactions and in bulk edit, Revolut products mapped to
pockets, turning an account into a pocket), and comdirect CSV import (card
dates, cash withdrawals, transfers to your own accounts, "money from people"
you decide on each import).

### ✅ v0.5.11 — Calmer background
Background mood is optional (off by default, always calm) and much softer
when on.

### ✅ v0.5.12 — Transfers without a category
Transfers between your accounts need no category; withdrawals from a
category-linked savings, investment or debt account lower its monthly total.

### ✅ v0.6.0 — Tide for Mac
Native macOS app on the same code: sections as a segmented control in the
toolbar, Activity as a sortable table with an inspector, menu commands and
keyboard shortcuts, Settings window. Data moves between iPhone and Mac with
backups until iCloud sync.

### ✅ v0.6.1 — Desktop look
Accounts sidebar (per-screen toggle) that filters Activity, multi-column
Home, Plan, Wealth and Reports, month shortcuts.

### ✅ v0.6.2 — Verified filter, Mac extras
Verified filter, drag and drop for backups and CSV, menu bar Add Transaction,
PDF export on the Mac, Edit for pocket-move transfers.

### ✅ v0.6.3 — Sync folder and Mac tools
Sync through any cloud folder (ask before restoring or merging), receipts
from PDF files, Accounts / Budgets / Places tables, printing, receipt
preview on the Mac.

### ✅ v0.6.4 — Change a transfer's destination in place
Tap To on a transfer's detail screen to pick another account.

### ✅ v0.6.5 — Wider Mac screens, account graphs
Plan budget bar and columns, Reports tile charts, Home and Wealth tiles, account graph with every transaction, 15-transaction default with Show all.

### ✅ v0.6.6 — Fewer price requests
Prices twice a day in one batch; the evening price is the close; history only for gaps.

### ✅ v0.11.0 — Settings, redesigned
Grouped by topic with current values: one list on the iPhone, a sidebar on the Mac.

### ✅ v0.11.1 — Safer data, Mac fixes
Shared budgets can't be replaced from a partner's device, backups are required before big changes, and Mac Activity matches the iPhone.

### ⏳ v0.11.2 — Numbers that add up, then looks and speed (queued)
From the code reviews; not built yet. Found by reading the code.

Totals and balances:
- Money moved out of a savings goal lowers what's saved. "Put aside" in recaps and reports takes it off too.
- Closing an account or removing an asset keeps its value in past net worth (may need a closed-on date in the data).
- "Set balance" changes today's balance only, not last month's confirmed one (may need a new data field).
- Trading 212 stock splits are applied instead of skipped.
- Trading 212 deposits and withdrawals: ask when the same transfer is already there from a bank import, and the other way round.
- Imports of older foreign transactions: wait for that day's ECB rate before saving; ask when there is none, never count 1:1. Remove the "90 days" text.
- Editing a settled reimbursement or its refund works the settlement out again.
- Editing a purchase's amount updates its RevPoints (hand-set ones stay).
- Debt payments: one month of interest a month, not one per payment; CSV imports are split too.

Reports and budgets:
- Yearly recap: compare budgets only over the months that had one; count rolled-over money.
- Compare part of a month or year with the same part before; year overview averages, best and worst leave out the unfinished month.
- Averages, tips and "days without spending" leave out the time before the first entry.
- With a custom month start, "This year" and the year overview cover the same dates.
- Budget alerts also while another month is on screen.
- Deleting or merging a category moves everything with it: recurring items, subscriptions, goals, linked accounts and tidy-up rules (merge also: budgets).

Looks and speed:
- Percent sign wrapping on Home; trend charts dipping below zero, showing months before the first entry, and an empty last budget month.
- Red bulk Delete button; grey band behind scrollers; "€ / %" switch spacing; currency position and "0,00" on the Add screen.
- One colour for higher spending; contradicting insights; "4 tips" showing 3; one Mac Settings window.
- Keep saved month totals with iCloud on; read changes off the main thread safely.
- Future-dated entries: balances and budgets should agree.
- Share the Activity filtering between iPhone and Mac; move bulk-edit saving out of the view; Mac CI screenshots that aren't cut off.

### ✅ v0.10.2 — Budget arrives from iCloud on a new device

### ✅ v0.10.1 — Mac on TestFlight
Sandboxed Mac app under the iPhone app's identifier, TestFlight upload for
both, and a new iCloud container with the encrypted schema.

### ✅ v0.10.0 — Widgets, welcome, recaps
Widgets, welcome setup, who changed what, monthly and yearly recap; safer
starting, full exchange rate history, one main number on Plan, + on every
tab, Settings in groups with search.

### ✅ v0.9.3 — Cleaned up
A full read through the code: fixes for recurring items, undo, debts and
place merges, and less work while drawing.

### ✅ v0.9.2 — iPhone label
The name under the iPhone icon is "Tide" again ("Tides" is taken at Apple).

### ✅ v0.9.1 — Tides
The app is now called Tides, with the Moonset icon. Identifiers, the iCloud
container and data file names keep "Tide".

### ✅ v0.9.0 — Faster
Backups and imports, Activity, charts, reports, logos, Mac window switching; transactions indexed by date.

### ✅ v0.8.9 — Privacy and other fixes
Lock screen over everything, Mac card filters, notifications, logos, undo.

### ✅ v0.8.8 — iCloud sync and sharing
In-place upgrades, calmer first start, no early recurring posting, clearer status and sharing fixes.

### ✅ v0.8.7 — Keeping your data safe
Fixes for values that could be changed or lost without notice, and "Check my data".

### ✅ v0.8.6 — Creating the iCloud tables, fixed
Schema creation runs in its own container; failures show full detail.

### ✅ v0.8.5 — iCloud errors say why
Real reasons for iCloud errors; Debug builds create the CloudKit schema for deployment.

### ✅ v0.8.4 — Share with your partner
Invite and join through CloudKit sharing: a second (shared) store, Apple's share sheet, invitation kept across a restart.

### ✅ v0.8.3 — Encrypted fields
Amounts and free-text fields are end-to-end encrypted in iCloud (schema v22). Photos not yet.

### ✅ v0.8.2 — Team set in the project
The Apple Developer team is committed to the project, so fresh downloads sign without picking it.

### ✅ v0.8.1 — iCloud sync on the Mac
Mac signed with your team and iCloud entitlements; same opt-in switch. Sharing with a partner and encrypted fields next.

### ✅ v0.8.0 — iCloud sync (iPhone)
Opt-in iCloud sync of your own devices through CloudKit mirroring; Mac, sharing and encryption follow in 0.8.x.

### ✅ v0.7.22 — TestFlight from GitHub
Manual GitHub workflow that archives, signs and uploads the iPhone app to TestFlight (needs four secrets; untested until the first real run).

### ✅ v0.7.21 — Net worth in detail
Tap the net worth chart for the total by account and month, gap detection, and month-end balances you enter yourself (no schema change).

### ✅ v0.7.20 — Loyalty cards
Loyalty cards with a full-screen, full-brightness code (schema v21); Apple Wallet pass signing built but untested until a paid developer account exists.

### ✅ v0.7.19 — Find things
Search by asking in Activity (plain rules, chips you can switch off) and optional Spotlight indexing of transactions, places and accounts.

### ✅ v0.7.18 — Wealth and planning
Other assets in net worth (schema v20), savings suggestions (suggest only), What if? planner for stopping work or reaching an amount.

### ✅ v0.7.17 — Salary-day months
Settings → "Month starts on day …" (1–28); a month is named after the calendar month holding most of its days; Plan, Reports, Home, goals and recurring items follow it.

### ✅ v0.7.16 — Subscriptions and notifications
Price-rise warnings with the yearly difference, "Still using this?" check-in (Yes / Not sure / Cancel, interval or off), five local notifications each switchable (schema v19).

### ✅ v0.7.15 — Organise
Rules (suggest only; Apply or Skip) and tags with filters, totals and export (schema v18); Plan tile line on one row.

### ✅ v0.7.14 — Safer editing
Undo after deleting (bar + ⌘Z), duplicate checks on import with an "import anyway" switch, Hide amounts (Settings, Mac menu ⌃⌘H, iPhone top bar).

### ✅ v0.7.13 — Cash
Cash group in the sidebar and Wealth, Add cash… in the sidebar and the transaction editor, per-account "Transactions change the balance" (schema v17).

### ✅ v0.7.12 — Clearer Plan header, easier clicks, quicker after pauses
Plan header leads with what's left (pace bar, per-day figure, bills inside), App Nap held off 3 min after use on the Mac, whole page tiles and column titles clickable; add tiles stay beside their tiles when there is room (TileWrap).

### ✅ v0.7.11 — Account pages list like Activity
Mac account pages use Activity's list (pages, sorting, menu, keys), Transactions per page setting, SwiftUI-drawn Activity buttons.

### ✅ v0.7.10 — Activity in pages, quicker Activity and Plan
Mac Activity 50 a page in a SwiftUI list (no table component), Plan goals wrap, Owed card loads once.

### ✅ v0.7.9 — Mac tabs in macOS's tab container
SwiftUI TabView on the Mac (Plan ~280 → ~130 ms on CI), Help ▸ Measure Tab Switching, quicker CI.

### ✅ v0.7.8 — Quicker Mac tab switching
Tabs kept built, same toolbar on every tab (tab actions in the page), shared glass container per page, layout measured once; CI profiles tab switches.

### ✅ v0.7.7 — Budget bars, lighter Plan
Bar per category in Where the budget goes, one-level Plan layout, Mac tab timing in three setups.

### ✅ v0.7.6 — Scrolling accounts again
No pointer-driven graph picks, account page figures cached, thinned graphs, Liquid Glass default, Mac tab timing on CI.

### ✅ v0.7.5 — Category, balances
Category sheet on the Mac, Set balance…, check-in shows the confirmed balance.

### ✅ v0.7.4 — Wealth and Reports load faster
Month-end balance histories load each account's transactions once; tab timing test on CI.

### ✅ v0.7.3 — Faster screens, Mac Activity filters
Balance cache, Activity rows built once, comparison kept; time frame, category/account/amount filters on the Mac.

### ✅ v0.7.2 — Mac: smoother screens
Lighter cards on the Mac (Liquid Glass optional), layout cache, recent accounts first.

### ✅ v0.7.1 — Mac: calmer tab switching
One backdrop per window, Activity toolbar moved into the screen.

### ✅ v0.7.0 — A fuller Mac app
Several windows, Quick Look, hover and right-click menus, Mac forms, linked account graph, tile charts, Recent table, compact Plan cards, update check, two price updates a day only.

### Planned next (each its own release, in this order; the order can change)
Each release is small and gets its own plan and "run" first. Anything that
touches data, schema or totals says so. Everything here runs on the device.

### v0.8 — iCloud sync & couples (0.8.0/0.8.1 shipped: iPhone and Mac sync; partner sharing and encrypted fields next)
Sync across your iPhone and Mac with end-to-end encrypted sensitive fields
(amounts, places, notes, account names, balances), partner invite (CloudKit
share), "who paid" from iCloud identity, private categories, splits and
who-owes-whom, notifications.

### Later
- Widgets, Live Activity, Siri / Shortcuts (moved from v0.5; widgets may need
  a paid developer account for the shared data container)
- Possible new app name (to be decided)
- Receipt line items suggesting a split by category
- On-device AI (Apple's Foundation Models; iPhone 15 Pro or newer with Apple
  Intelligence, hidden elsewhere; private and offline): smarter categories and
  place names for imports, asking questions about your money in your own
  words (Tide does the sums, the model writes the answer; the rule-based
  "search by asking" in v0.7.19 comes first), receipt items split by category, a short
  monthly recap in plain words. Planned, not scheduled; check what iOS 27
  changes in the framework first.
- Nearby place suggestions from your location (Apple Maps)
- Apple Wallet import if FinanceKit comes to the EU
- iPad layout
- Current holdings as a performance bar chart with 1m / 1y / all periods
- v1.0: polish, onboarding, TestFlight / App Store
