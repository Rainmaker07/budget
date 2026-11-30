# Performance

Timing tests (`TideTests/PerformanceTests.swift`) build a big household
(about 6,000 transactions at 300 places over 3 years, with trips and
subscriptions) and time the slow paths. CI prints them as `TIMING …` lines.

Measured on the CI iPhone simulator, in milliseconds.

| Path | 0.5.2 | 0.5.3 |
|---|---:|---:|
| Month summary (Home/Plan), again | 6 | (pending) |
| Trips, again | 91 | (pending) |
| Subscription suggestions, first | 469 | (pending) |
| Subscription suggestions, again | 436 | (pending) |
| Places ranked, again | 19 | (pending) |
| All-time breakdown | 86 | (pending) |
| Edit one transaction, then refresh | 94 | (pending) |
