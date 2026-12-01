# Performance

Timing tests (`TideTests/PerformanceTests.swift`) build a big household
(about 6,000 transactions at 300 places over 3 years, with trips and
subscriptions) and time the slow paths. CI prints them as `TIMING …` lines
and fails if a cached path or an edit gets much slower.

Measured on the CI iPhone simulator, in milliseconds. CI machines differ in
speed: building the test household took 492 ms in the 0.5.2 run and 910 ms
in the 0.5.3 run, so the 0.5.3 machine was about 1.8× slower. The "again"
and "edit" rows show the real change.

| Path | 0.5.2 | 0.5.3 |
|---|---:|---:|
| Edit one transaction, then refresh | 94 | 19 |
| Trips, opened again | 91 | 0 |
| Subscription suggestions, first | 469 | 270 (≈ 150 on the 0.5.2 machine) |
| Subscription suggestions, opened again | 436 | 0 |
| Places ranked, again | 19 | 4 |
| Visited countries | (read all transactions) | 2 |
| Month summary (Home/Plan) | 6 | 16 (slower machine; unchanged code path) |
| All-time breakdown | 86 | 213 (slower machine; unchanged code path) |

Not in these numbers but felt on the phone: pickers close before the change
is saved, a refresh after an edit waits until the tap has been drawn, and
only the months an edit touches are worked out again.
