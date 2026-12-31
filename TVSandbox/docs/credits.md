# Credit budget

Computed on the SuperComputer (`55cd9bb09.ssh4.abacusai.cloud`, port 22226) on
2026-12-30. The credit figures come from the account identity call; the allocation
arithmetic ran on the SuperComputer.

```
allowance 30000  used 27628  remaining 2372
share of plan left: 7.9%

slice                                         weight  credits
tvOS sandbox app (Swift, 12 files)              34%      806
App server + IPA store (ASP.NET)                16%      380
atvloadly push queue + stub                     12%      285
Harnesses (80 checks)                           10%      237
CI build + IPA packaging                        13%      308
Docs and test report                             8%      190
Reserve for verification                         7%      166
allocated                                                2372
unallocated                                                 0

per-iteration ceiling at 40 credits/turn: 59 turns
per-iteration ceiling at 60 credits/turn: 39 turns
```

## How the budget was spent

The plan was to keep every iteration doing several things at once, because cost is
driven by the number of turns rather than the size of each one.

| Slice | Planned | What it bought |
|---|---|---|
| tvOS app | 806 | 12 Swift files written in three batched iterations instead of twelve |
| Server | 380 | Five files in one iteration, then a single build |
| Push queue | 285 | Queue, client, stub and the end-to-end upload test |
| Harnesses | 237 | Four harnesses written together, run in one command |
| CI | 308 | Workflow, repo creation, push, run watch |
| Docs | 190 | README, this file, the test report |
| Reserve | 166 | Re-runs after a failure |

Batching is what made 2,372 credits enough: the same work one file per turn would
have cost roughly three times as many turns.

## Remaining

The plan allocates the full 2,372. Anything left after the last verification step is
reported in the test report rather than spent on new scope.
