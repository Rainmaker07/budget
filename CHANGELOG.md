# Changelog

All notable changes to Tide. Versions follow `MAJOR.MINOR.PATCH`; the
version is shown in the app (Settings → About, and at the bottom of Home).

## 0.3.1 — Investments, logos & polish

### New
- **Investments**: holdings in investment accounts with value, gain/loss,
  allocation, what you put in vs. market growth, dividends and realized
  gains; sold positions listed separately. Each holding has a price chart,
  its trades, and Buy / Sell / Set price.
- **Live prices from EODHD** (free plan, ~15 min delayed): only during Xetra
  hours (Mon–Fri 9:00–17:30), at most once per interval (1 hour by default;
  15 or 30 minutes with a paid plan), one closing-price update per trading
  day, cached on the phone, with a "stale" badge when a price is out of
  date. Tide never uses more than 18 of the 20 daily requests.
- **Trading 212 import** (investment account → ⋯): buys, sells, dividends
  (with withholding tax), interest and deposits/withdrawals from the
  History CSV, with a preview; re-importing never duplicates.
- **Dividends and interest** are investment income (Other income ›
  Interest & dividends), linked to the holding.
- **Automatic brand logos** for places via logo.dev, fetched once and kept on
  the phone. Set a place's **website** for better matches, or **Remove
  automatic logo**. Your own logos always win. On by default.
- **Settings → Connections**: EODHD and logo.dev keys (stored in the
  Keychain), test button, price interval, request counter, "Find logos for
  my places".
- **Whose account**: accounts and cards have an owner (a person or Joint).

### Changed
- The wide "Add transaction" bar is now a small floating **＋ Add** pill
  that shrinks to ＋ while you scroll.
- Settings and all list/form screens use frosted-glass rows on Tide's
  background instead of plain white.
- Tide's database is encrypted on the iPhone whenever it's locked.

### Under the hood
- Database schema v5 (holdings, trades, daily prices, account owner,
  automatic logos, withholding tax) with automatic upgrade.
- New tests: positions and realized gains, Xetra hours and refresh rules,
  Trading 212 parsing and import, portfolio values and balances, logo
  priority, v4 → v5 migration.

## 0.3.0 — Wealth, accounts & your data

### New
- **Wealth tab**: net worth with a 12-month chart (assets vs. debts, change
  vs. last month and last year), all your accounts and cards grouped by type
  with live balances, and a savings-rate chart.
- **Accounts and cards** as transaction sources: current accounts, debit
  cards (spending from their account), credit cards, cash, savings,
  investments and loans, each with bank, last 4 digits, currency and color.
  Each person can have a **default account**. Account pages show balance
  over time and their transactions.
- **Transfers between accounts** (to savings, paying off a card or loan).
  Debt payments are split into **interest and principal** automatically.
- **Month-end check-in**: confirm or correct each balance at the end of the
  month; corrections carry forward.
- **Debt payoff planner**: avalanche, snowball or your own order, extra
  payment slider, debt-free date, interest saved vs. minimums only.
- **Net worth milestone goals.**
- **Split by category**: divide one transaction across several categories
  (amounts or percentages, evenly, or "rest"); budgets count each part.
- **This month vs. before**: Home card with spending so far vs. the same
  day last month; tap for the full chart (last month, 3-month average or
  same month last year; any category; drag to compare days).
- **Export**: full backup (.tide), transactions as CSV, and an automatic
  weekly backup in Files → On My iPhone → Tide.
- **Import**: restore a backup (**replace** or **merge**), and import
  transactions from Tide's CSV or **any bank CSV** (match the columns once;
  duplicates are skipped).
- **Country** on every transaction and place (home country in Settings),
  filled in from the place or currency; flags in Activity.
- **Quick changes on a transaction**: tap Paid by, Account, Category or
  Country to change it without opening Edit.
- **Month history**: the calendar lists every month with transactions.
- **Currencies**: Indian rupee added, recently used currencies first, and a
  searchable list of every currency.
- **Remember the last date**: after entering a transaction for an earlier
  day, the next one starts on that day (5 minutes by default; adjustable).
- **Cents-first entry** (Settings): typing 8 gives 0,08 €; the pad shows a
  00 key.

### Fixed
- Repeat / Duplicate / Delete buttons no longer break words; they're round
  quick-action buttons with one-line labels.
- The pencil badge on place logos is gone (change the logo via ⋯).
- The tab bar stays visible, so the end of a list is never hidden behind it.

### Under the hood
- Database schema v4 (split lines, card details, default accounts,
  countries) with automatic upgrade from every earlier version.
- New tests: cents-first entry, debt planner, CSV parsing, countries and
  trips, month comparison, balances, debt payments, check-ins, splits,
  backup round-trip and merge, CSV import, remembered date, v3 → v4.
- CI screenshots now include German formatting with large text and
  scrolled-to-bottom views.

## 0.2.0 — Budgeting

### New
- **Plan tab**: set a budget for every category each month. Tap a category
  to set its amount, with suggestions from last month, your 3-month average,
  and what's been spent so far. Step between months with the arrows.
- **Copy last month** and **Fill with 3-month averages** to set up a month
  in one tap.
- **Roll over**: per category, unspent money (or overspending) moves into
  next month's budget.
- **Every Euro mode in full**: income you received but didn't assign carries
  into the next month; the Plan header shows what's ready to assign (or
  over-assigned). **Move money** between categories.
- **Goals**: create and edit goals to save up, build an emergency fund
  (N months of your average spending), or pay off a debt. Link a category and
  transfers there count automatically. Shows how much is needed each month
  and whether you're ahead, on pace or behind.
- **Recurring items**: salary, rent and subscriptions are added on their date,
  weekly, monthly, quarterly or yearly. Choose "Add automatically" or "Ask me
  to confirm"; items to confirm appear on Home with Confirm / Skip.
  "Repeat" on any transaction turns it into a recurring item.
- **Upcoming bills**: safe to spend subtracts recurring expenses still due
  this month.
- **Activity filters** by category, account and amount range.
- **ECB exchange rates**: when paying in another currency, Tide suggests the
  euro amount using the European Central Bank's reference rate for that day
  (one tap to use it; your bank's amount is still best).

### Changed
- "Set up your budgets" on Home now takes you to the Plan tab.
- Goal cards show real progress and pace.

### Under the hood
- Database schema v3 (recurring items, goal months) with automatic upgrade
  from 0.1.0 and 0.1.1 data.
- New tests: recurrence schedules, carry-over, Every Euro, goal pace, ECB
  parsing, budgets, recurring posting, v2 → v3 migration.

## 0.1.1 — Editing, places & settings

### New
- **Settings** (tap the avatars on Home): household name, people, budgeting
  style, categories, places, and About with the version number.
- **Manage categories and subcategories**: add, rename, change icon and
  color, reorder by dragging, move a subcategory to another category, hide,
  and delete. Deleting a category with transactions asks where to move them
  (or lets you hide it instead, keeping its history).
- **Edit transactions**: tap any transaction for its detail page, then Edit,
  Duplicate or Delete. Swipe in Activity for Edit and Delete. Notes are back.
- **Places**: a Place field right under the amount, with suggestions as you
  type, recent places, and the category filled in from your last visit.
- **Total spent per place**: Activity → Places lists every shop or vendor
  with total, visits and average, for this month, this year or all time.
  Each place has a page with a 6-month chart and all its transactions.
- **Rename and merge places** (e.g. "REWE" and "Rewe").
- **Place logos**: choose a photo, emoji or symbol, or use the automatic
  colored initial.
- **New transaction list**: one card per day with Today / Yesterday headers
  and day totals, place logos with who paid, search, and quick filters
  (All, Expenses, Income, Transfers, per person).
- The version number is shown in the app.

### Changed
- Quick Add no longer opens with the number pad: tap the amount to open it,
  tap Done, anywhere else, or scroll to close it.
- Long-press a category chip (or tap the slider button) to edit categories.

### Fixed
- Spending in a category without a budget no longer turns the background
  amber. With no budgets at all, Home shows "Spent this month" and a calm
  "Set up your budgets" card instead of a negative "safe to spend".

### Under the hood
- Database schema v2 (places) with an automatic upgrade from 0.1.0 data.
- App test suite (migration, categories, places) runs in CI next to the
  TideKit tests; CI screenshots cover the new screens and retry uploads.

## 0.1.0 — Foundation

- Xcode project for iOS 27, Liquid Glass design system and a background
  that tints with the month's budget health.
- Home (safe to spend / ready to assign, budget rings, goals, recent),
  Quick Add with multi-currency support, and a basic Activity list.
- Core Data model ready for iCloud sharing, starter categories, demo data.
- CI on GitHub's Macs: tests, build, and screenshots.
