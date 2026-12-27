# Tides

**Version 0.10.2** · [Changelog](CHANGELOG.md) · [Roadmap](docs/PLAN.md)

A calm, Liquid Glass budget app for couples, for iOS 27 and macOS 27.

Track income, expenses, savings, investments and debts, budget each category
by month, and see where your money goes, place by place. Euro first, with
any currency allowed for spending abroad.

## Features

- **Home**: safe to spend (or ready to assign), recurring items to confirm,
  budget rings per category, goals, recent transactions; the background
  tints with how the month is going
- **Plan**: monthly budgets per category with suggestions, copy last month,
  3-month averages, roll-over, Every Euro assigning and moving money, goals
  with monthly targets and pace, recurring income and bills, planned income
  (counts toward ready to assign until the month is over)
- **Quick Add**: amount pad on tap, place with suggestions, category filled
  in from your last visit, who paid, account, note, any currency (with ECB
  exchange rate suggestions)
- **Activity**: one card per day, search, filters (type, person, category,
  account, amount), select many to edit or delete, and a **Places** view
  with total spent per shop or vendor
- **Wealth**: net worth over time, accounts and cards with balances and
  owners, pockets inside accounts to keep money apart, month-end check-in, savings rate, debt payoff planner
- **Precious metals**: coins and bars valued by pure weight, prices twice a day
- **RevPoints**: points per transaction, suggested from your rate, redemptions
- **Investments**: holdings with live prices (EODHD), Trading 212 import,
  cash, returns from what you deposited, allocation, dividends, sold
  positions as a bar chart
- **Reports**: calendar (spent and upcoming), spending breakdowns, cash flow
  with forecast, where money goes, trends, ways to improve, budget history,
  year overview, trips with a world map, savings & investing, income per
  month (received vs. planned, by category and source), net worth ahead
  (projected from past income and spending); PDF/CSV export
- **Recaps**: each month and year in plain words, written on the device
- **Widgets** (iPhone): safe to spend and upcoming bills, on the Home Screen
  and Lock Screen
- **Together**: share the budget with a partner through iCloud and see who
  added or changed what
- **Brand logos** for places (logo.dev), set up in Settings → Data & iCloud → Connections
- **Transaction detail & editing**: edit, duplicate, delete, split across
  categories, quick changes (who paid, account, category, country)
- **Your data**: full backups (.tide), CSV export, weekly automatic
  backups, restore (replace or merge), CSV import from any bank, Revolut
  statements with your accounts or pockets matched, comdirect and Sparkasse
  exports
- **Places**: totals, visits, 6-month chart, logos, rename and merge
- **Categories**: income, expenses, savings, investments and debts with
  subcategories; add, edit, reorder, move, hide, delete
- **Organise and find**: tags, rules (suggest only), undo after deleting, duplicate checks on import, search by asking ("groceries in march"), optional Spotlight, other assets in net worth, What if? planner, subscriptions check-ins, notifications, salary-day months, Hide amounts
- **Loyalty cards**: shop cards with a code shown full screen at full brightness; Apple Wallet once a paid developer account is set up
- **Settings**: household and people, Limits or Every Euro budgeting, About

Screenshots from every CI build are on the
[`ci-screenshots`](../../tree/ci-screenshots) branch.

## Run it on your iPhone

1. Open `Tide.xcodeproj` in **Xcode 27**.
2. Select the **Tide** target → *Signing & Capabilities* → choose your
   **Team** (a free Apple ID works for installing on your own phone). If the
   bundle ID `app.tide.Tide` is taken, change it to something unique, e.g.
   `com.yourname.tide`.
3. Plug in your iPhone (or pick it over Wi-Fi), select it as the run
   destination, and press **Run**.

Updating from an older version keeps your data: Tides upgrades its database
automatically on first launch.

With a free Apple ID the app stops opening 7 days after installing. Tides
shows the exact time in Settings → About and reminds you a day and 3 hours
before; just press **Run** in Xcode again (your data stays).

## Run it on your Mac

Install it from TestFlight (the same app entry as the iPhone's). Or build it:

1. In Xcode, pick the **TideMac** scheme and **My Mac** as the run destination.
2. Press **Run** (it needs your Team under *Signing & Capabilities* for iCloud).

The Mac app keeps its own data. To bring your iPhone data over, on the
iPhone go to Settings → Data & iCloud → Export, import & backups and send the `.tide` file to the
Mac (AirDrop). On the Mac, use **Import & Export** (⇧⌘I) → Restore. The same
way works back to the iPhone. iCloud sync replaces this later.

On the Mac: sections in the toolbar (⌘1 – ⌘5), ⌘N adds a transaction,
Activity is a table (click a column to sort) with the selected transaction
in the inspector on the right (⌥⌘I hides it), double-click edits, ⌫ deletes,
Space marks a transaction verified, ⌘, opens Settings. Receipt scanning with
the camera, app icons and PDF report export are iPhone-only for now.

### Demo data

To look around with a realistic month of sample data, edit the scheme
(*Product → Scheme → Edit Scheme → Run → Arguments*) and tick the
`-demo YES` argument. Demo data lives in memory only and never touches your
real data.

## Project layout

```
Tide.xcodeproj          Xcode project (folders are synced automatically)
Tide/
  App/                  App entry, app-wide model, month snapshot, version info
  Mac/                  The Mac app: window, toolbar sections, Activity table + inspector
  DesignSystem/         Glass components, background, palette, logos, pickers
  Features/             Home, Quick Add / editor, Activity, Places, Settings…
  Persistence/          Core Data schema (versioned, in code), migration, stores, demo data
  Resources/            World map outlines (Natural Earth, public domain)
TideTests/              App tests: migrations, categories, places, budgets, recurring, reports
Packages/TideKit/       Pure Swift logic: money, currencies, months, budget engine, places (+ tests)
.github/workflows/      CI: tests, build, simulator screenshots, release tags
```

## CI

Every push runs on GitHub's macOS runners:

1. `swift test` for TideKit
2. builds the app and runs the app tests in an iPhone simulator
3. launches it with demo data and takes screenshots in light and dark mode
4. creates release tags listed in `.github/release-tags.txt`
