# python3 tools/joint_summary.py evidence/g05/ci.json evidence/g05/medium.json --by-nodes

Joint-fault layer measurements

| file | cases | steps | engine s | engine ms/step | engine peak MB | model+gen s | exchanges | fallback / incremental | regressed applies | lost / dup | restarts / crashes | rollbacks | saves (dropped) | backups (dropped) | imports (+device) | compactions (cert. refused) | campaigns (devices compacted) | tombstones reclaimed | trims / forgets | offline periods | convergence phases | max history / node | final tombstones / node | peak tombstones (any node) | peak cards (any node) | snapshot MB | reply MB | backup MB |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| ci.json 3 replicas | 6 (0 failed) | 3,483 | 0.8 | 0.217 | 10.7 | 2.9 | 265 | 168 / 184 | 24 | 66 / 31 | 82 / 36 | 18 | 26 (2) | 22 (0) | 36 (+6) | 153 (41) | 0 (0) | 265 | 51 / 26 | 39 | 10 | 36 | 34 | 34 | 67 | 0.4 | 0.09 | 0.02 |
| ci.json 5 replicas | 4 (0 failed) | 3,258 | 0.5 | 0.153 | 10.7 | 2.5 | 232 | 224 / 318 | 5 | 46 / 34 | 52 / 35 | 10 | 17 (1) | 12 (1) | 29 (+4) | 103 (27) | 0 (0) | 102 | 36 / 26 | 41 | 7 | 19 | 22 | 22 | 44 | 0.7 | 0.07 | 0.01 |
| ci.json 10 replicas | 2 (0 failed) | 4,102 | 0.6 | 0.135 | 10.7 | 3.0 | 144 | 323 / 711 | 5 | 39 / 21 | 32 / 19 | 6 | 7 (0) | 5 (0) | 12 (+2) | 55 (8) | 0 (0) | 33 | 5 / 7 | 35 | 4 | 16 | 18 | 18 | 50 | 1.1 | 0.14 | 0.00 |
| medium.json 3 replicas | 8 (0 failed) | 41,539 | 18.9 | 0.455 | 13.0 | 158.0 | 3,001 | 2,008 / 1,154 | 618 | 614 / 360 | 1,208 / 693 | 236 | 330 (266) | 177 (57) | 563 (+8) | 1,925 (649) | 0 (0) | 25,407 | 574 / 395 | 435 | 39 | 59 | 303 | 303 | 350 | 38.6 | 0.72 | 1.34 |
| medium.json 5 replicas | 8 (0 failed) | 48,436 | 35.2 | 0.726 | 15.4 | 283.6 | 3,433 | 2,621 / 1,919 | 463 | 654 / 407 | 1,131 / 669 | 227 | 367 (243) | 158 (63) | 610 (+8) | 2,028 (656) | 0 (0) | 26,188 | 595 / 353 | 705 | 28 | 170 | 394 | 394 | 492 | 92.7 | 1.03 | 1.78 |
| medium.json 10 replicas | 8 (0 failed) | 71,350 | 74.6 | 1.046 | 19.4 | 650.8 | 3,812 | 4,110 / 4,583 | 286 | 825 / 431 | 1,113 / 713 | 206 | 356 (145) | 160 (94) | 656 (+8) | 2,072 (576) | 0 (0) | 7,047 | 582 / 405 | 1,432 | 17 | 427 | 453 | 453 | 575 | 229.8 | 1.58 | 1.85 |

Recovery time per event class (engine wall, µs): mean / longest [events]

| file | restart | crash | rollback | import | save | backup |
|---|---|---|---|---|---|---|
| ci.json 3 replicas | 924 / 34,058 [82] | 245 / 826 [36] | 367 / 3,602 [18] | 911 / 30,860 [42] | 341 / 2,473 [26] | 103 / 268 [22] |
| ci.json 5 replicas | 405 / 1,437 [52] | 363 / 3,741 [35] | 117 / 307 [10] | 129 / 539 [33] | 261 / 1,334 [17] | 73 / 211 [12] |
| ci.json 10 replicas | 419 / 1,015 [32] | 347 / 1,135 [19] | 292 / 347 [6] | 150 / 551 [14] | 217 / 333 [7] | 70 / 215 [5] |
| medium.json 3 replicas | 2,375 / 17,224 [1,208] | 2,155 / 14,295 [693] | 910 / 4,818 [236] | 1,426 / 14,363 [571] | 1,140 / 7,526 [330] | 850 / 4,863 [177] |
| medium.json 5 replicas | 3,073 / 15,815 [1,131] | 2,714 / 13,805 [669] | 1,114 / 5,319 [227] | 1,778 / 12,286 [618] | 1,379 / 6,090 [367] | 1,179 / 7,393 [158] |
| medium.json 10 replicas | 2,853 / 22,266 [1,113] | 2,590 / 10,794 [713] | 1,002 / 3,514 [206] | 1,839 / 10,035 [664] | 1,320 / 11,850 [356] | 1,111 / 4,436 [160] |

# python3 tools/joint_summary.py evidence/g05/long_n3.json evidence/g05/long_n5.json evidence/g05/long_n10.json

Joint-fault layer measurements

| file | cases | steps | engine s | engine ms/step | engine peak MB | model+gen s | exchanges | fallback / incremental | regressed applies | lost / dup | restarts / crashes | rollbacks | saves (dropped) | backups (dropped) | imports (+device) | compactions (cert. refused) | campaigns (devices compacted) | tombstones reclaimed | trims / forgets | offline periods | convergence phases | max history / node | final tombstones / node | peak tombstones (any node) | peak cards (any node) | snapshot MB | reply MB | backup MB |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| long_n3.json all | 1 (0 failed) | 160,876 | 131.0 | 0.814 | 51.7 | 1,142.9 | 11,742 | 7,645 / 3,837 | 2,611 | 2,087 / 1,339 | 4,398 / 2,589 | 946 | 1,139 (1,132) | 623 (184) | 2,146 (+1) | 9,671 (2,650) | 81 (2,389) | 179,843 | 2,192 / 1,394 | 1,564 | 81 | 0 | 432 | 732 | 508 | 309.5 | 3.27 | 11.20 |
| long_n5.json all | 1 (0 failed) | 72,829 | 85.7 | 1.176 | 35.1 | 779.3 | 4,867 | 3,596 / 2,021 | 962 | 997 / 546 | 1,729 / 1,043 | 353 | 516 (502) | 222 (84) | 871 (+1) | 3,899 (1,058) | 33 (1,036) | 403,249 | 840 / 564 | 1,061 | 33 | 0 | 37 | 1,075 | 804 | 234.7 | 1.51 | 4.46 |
| long_n10.json all | 1 (0 failed) | 60,661 | 299.7 | 4.940 | 56.5 | 3,096.3 | 3,146 | 3,320 / 2,541 | 564 | 598 / 350 | 865 / 506 | 231 | 234 (209) | 107 (37) | 485 (+1) | 2,133 (534) | 17 (655) | 386,753 | 424 / 330 | 1,131 | 17 | 0 | 1 | 1,779 | 1,774 | 915.3 | 1.09 | 4.88 |

Recovery time per event class (engine wall, µs): mean / longest [events]

| file | restart | crash | rollback | import | save | backup |
|---|---|---|---|---|---|---|
| long_n3.json all | 4,201 / 14,996 [4,398] | 3,966 / 14,772 [2,589] | 2,374 / 11,336 [946] | 3,244 / 14,851 [2,147] | 1,942 / 9,972 [1,139] | 1,710 / 4,012 [623] |
| long_n5.json all | 4,644 / 18,582 [1,729] | 4,560 / 21,332 [1,043] | 2,594 / 6,993 [353] | 3,962 / 14,051 [872] | 2,262 / 7,821 [516] | 1,992 / 6,509 [222] |
| long_n10.json all | 10,164 / 51,642 [865] | 10,490 / 41,741 [506] | 4,444 / 20,234 [231] | 7,963 / 35,255 [486] | 4,460 / 17,302 [234] | 4,740 / 22,765 [107] |
