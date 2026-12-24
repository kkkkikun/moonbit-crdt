# python3 tools/joint_summary.py evidence/g05/ci.json evidence/g05/medium.json --by-nodes

Joint-fault layer measurements

| file | cases | steps | engine s | engine ms/step | engine peak MB | model+gen s | exchanges | fallback / incremental | regressed applies | lost / dup | restarts / crashes | rollbacks | saves (dropped) | backups (dropped) | imports (+device) | compactions (cert. refused) | campaigns (devices compacted) | tombstones reclaimed | trims / forgets | offline periods | convergence phases | max history / node | final tombstones / node | peak tombstones (any node) | peak cards (any node) | snapshot MB | reply MB | backup MB |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| ci.json 3 replicas | 6 (0 failed) | 3,483 | 0.9 | 0.269 | 10.6 | 4.3 | 265 | 168 / 184 | 24 | 66 / 31 | 82 / 36 | 18 | 26 (2) | 22 (0) | 36 (+6) | 153 (41) | 0 (0) | 265 | 51 / 26 | 39 | 10 | 36 | 34 | 34 | 67 | 0.4 | 0.09 | 0.02 |
| ci.json 5 replicas | 4 (0 failed) | 3,258 | 0.8 | 0.257 | 10.6 | 3.1 | 232 | 224 / 318 | 5 | 46 / 34 | 52 / 35 | 10 | 17 (1) | 12 (1) | 29 (+4) | 103 (27) | 0 (0) | 102 | 36 / 26 | 41 | 7 | 19 | 22 | 22 | 44 | 0.7 | 0.07 | 0.01 |
| ci.json 10 replicas | 2 (0 failed) | 4,102 | 0.9 | 0.227 | 10.5 | 4.9 | 144 | 323 / 711 | 5 | 39 / 21 | 32 / 19 | 6 | 7 (0) | 5 (0) | 12 (+2) | 55 (8) | 0 (0) | 33 | 5 / 7 | 35 | 4 | 16 | 18 | 18 | 50 | 1.1 | 0.14 | 0.00 |
| medium.json 3 replicas | 8 (0 failed) | 41,539 | 24.4 | 0.586 | 12.7 | 210.1 | 3,001 | 2,008 / 1,154 | 618 | 614 / 360 | 1,208 / 693 | 236 | 330 (266) | 177 (57) | 563 (+8) | 1,925 (649) | 0 (0) | 25,407 | 574 / 395 | 435 | 39 | 59 | 303 | 303 | 350 | 38.6 | 0.72 | 1.34 |
| medium.json 5 replicas | 8 (0 failed) | 48,436 | 40.1 | 0.827 | 15.5 | 321.6 | 3,433 | 2,621 / 1,919 | 463 | 654 / 407 | 1,131 / 669 | 227 | 367 (243) | 158 (63) | 610 (+8) | 2,028 (656) | 0 (0) | 26,188 | 595 / 353 | 705 | 28 | 170 | 394 | 394 | 492 | 92.7 | 1.03 | 1.78 |
| medium.json 10 replicas | 8 (0 failed) | 71,350 | 77.1 | 1.081 | 19.4 | 674.6 | 3,812 | 4,110 / 4,583 | 286 | 825 / 431 | 1,113 / 713 | 206 | 356 (145) | 160 (94) | 656 (+8) | 2,072 (576) | 0 (0) | 7,047 | 582 / 405 | 1,432 | 17 | 427 | 453 | 453 | 575 | 229.8 | 1.58 | 1.85 |

Recovery time per event class (engine wall, µs): mean / longest [events]

| file | restart | crash | rollback | import | save | backup |
|---|---|---|---|---|---|---|
| ci.json 3 replicas | 1,286 / 29,286 [82] | 304 / 3,047 [36] | 246 / 1,472 [18] | 124 / 449 [42] | 1,900 / 22,220 [26] | 103 / 422 [22] |
| ci.json 5 replicas | 1,088 / 21,310 [52] | 374 / 4,719 [35] | 138 / 327 [10] | 150 / 1,267 [33] | 272 / 791 [17] | 70 / 228 [12] |
| ci.json 10 replicas | 966 / 11,487 [32] | 388 / 1,099 [19] | 313 / 409 [6] | 1,280 / 13,901 [14] | 607 / 2,776 [7] | 75 / 237 [5] |
| medium.json 3 replicas | 3,050 / 25,502 [1,208] | 2,671 / 24,104 [693] | 1,253 / 12,671 [236] | 1,913 / 22,480 [571] | 1,441 / 20,559 [330] | 999 / 5,582 [177] |
| medium.json 5 replicas | 3,441 / 21,813 [1,131] | 3,102 / 16,274 [669] | 1,324 / 6,326 [227] | 1,983 / 15,376 [618] | 1,572 / 6,137 [367] | 1,331 / 6,584 [158] |
| medium.json 10 replicas | 2,997 / 24,074 [1,113] | 2,686 / 12,209 [713] | 1,050 / 4,039 [206] | 1,935 / 12,942 [664] | 1,399 / 14,022 [356] | 1,255 / 6,527 [160] |

# python3 tools/joint_summary.py evidence/g05/long_n3.json evidence/g05/long_n5.json evidence/g05/long_n10.json

Joint-fault layer measurements

| file | cases | steps | engine s | engine ms/step | engine peak MB | model+gen s | exchanges | fallback / incremental | regressed applies | lost / dup | restarts / crashes | rollbacks | saves (dropped) | backups (dropped) | imports (+device) | compactions (cert. refused) | campaigns (devices compacted) | tombstones reclaimed | trims / forgets | offline periods | convergence phases | max history / node | final tombstones / node | peak tombstones (any node) | peak cards (any node) | snapshot MB | reply MB | backup MB |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| long_n3.json all | 1 (0 failed) | 160,876 | 131.1 | 0.815 | 52.4 | 1,264.4 | 11,742 | 7,645 / 3,837 | 2,611 | 2,087 / 1,339 | 4,398 / 2,589 | 946 | 1,139 (1,132) | 623 (184) | 2,146 (+1) | 9,671 (2,650) | 81 (2,389) | 179,843 | 2,192 / 1,394 | 1,564 | 81 | 0 | 432 | 732 | 508 | 309.5 | 3.27 | 11.20 |
| long_n5.json all | 1 (0 failed) | 72,829 | 87.7 | 1.204 | 35.1 | 867.0 | 4,867 | 3,596 / 2,021 | 962 | 997 / 546 | 1,729 / 1,043 | 353 | 516 (502) | 222 (84) | 871 (+1) | 3,899 (1,058) | 33 (1,036) | 403,249 | 840 / 564 | 1,061 | 33 | 0 | 37 | 1,075 | 804 | 234.7 | 1.51 | 4.46 |
| long_n10.json all | 1 (0 failed) | 60,661 | 329.6 | 5.434 | 55.8 | 3,354.5 | 3,146 | 3,320 / 2,541 | 564 | 598 / 350 | 865 / 506 | 231 | 234 (209) | 107 (37) | 485 (+1) | 2,133 (534) | 17 (655) | 386,753 | 424 / 330 | 1,131 | 17 | 0 | 1 | 1,779 | 1,774 | 915.3 | 1.09 | 4.88 |

Recovery time per event class (engine wall, µs): mean / longest [events]

| file | restart | crash | rollback | import | save | backup |
|---|---|---|---|---|---|---|
| long_n3.json all | 4,175 / 17,087 [4,398] | 3,962 / 26,677 [2,589] | 2,364 / 12,150 [946] | 3,261 / 15,683 [2,147] | 1,930 / 5,966 [1,139] | 1,738 / 11,529 [623] |
| long_n5.json all | 4,749 / 22,883 [1,729] | 4,672 / 30,478 [1,043] | 2,656 / 12,739 [353] | 4,081 / 15,102 [872] | 2,307 / 7,396 [516] | 2,039 / 7,279 [222] |
| long_n10.json all | 10,972 / 43,904 [865] | 11,405 / 42,276 [506] | 4,984 / 23,221 [231] | 8,772 / 35,180 [486] | 4,807 / 18,265 [234] | 5,044 / 21,855 [107] |
