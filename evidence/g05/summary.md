# python3 tools/joint_summary.py evidence/g05/ci.json evidence/g05/medium.json --by-nodes

Joint-fault layer measurements

| file | cases | steps | engine s | engine ms/step | engine peak MB | model+gen s | exchanges | fallback / incremental | regressed applies | lost / dup | restarts / crashes | rollbacks | saves (dropped) | backups (dropped) | imports (+device) | compactions (cert. refused) | campaigns (devices compacted) | tombstones reclaimed | trims / forgets | offline periods | convergence phases | max history / node | final tombstones / node | peak tombstones (any node) | peak cards (any node) | snapshot MB | reply MB | backup MB |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| ci.json 3 replicas | 6 (0 failed) | 3,483 | 0.5 | 0.131 | 10.7 | 2.9 | 265 | 168 / 184 | 24 | 66 / 31 | 82 / 36 | 18 | 26 (2) | 22 (0) | 36 (+6) | 153 (41) | 0 (0) | 265 | 51 / 26 | 39 | 10 | 36 | 34 | 34 | 67 | 0.4 | 0.09 | 0.02 |
| ci.json 5 replicas | 4 (0 failed) | 3,258 | 0.5 | 0.143 | 10.5 | 2.5 | 232 | 224 / 318 | 5 | 46 / 34 | 52 / 35 | 10 | 17 (1) | 12 (1) | 29 (+4) | 103 (27) | 0 (0) | 102 | 36 / 26 | 41 | 7 | 19 | 22 | 22 | 44 | 0.7 | 0.07 | 0.01 |
| ci.json 10 replicas | 2 (0 failed) | 4,102 | 0.7 | 0.178 | 10.4 | 2.4 | 144 | 323 / 711 | 5 | 39 / 21 | 32 / 19 | 6 | 7 (0) | 5 (0) | 12 (+2) | 55 (8) | 0 (0) | 33 | 5 / 7 | 35 | 4 | 16 | 18 | 18 | 50 | 1.1 | 0.14 | 0.00 |
| medium.json 3 replicas | 8 (0 failed) | 41,539 | 16.6 | 0.399 | 12.9 | 144.6 | 3,001 | 2,008 / 1,154 | 618 | 614 / 360 | 1,208 / 693 | 236 | 330 (266) | 177 (57) | 563 (+8) | 1,925 (649) | 0 (0) | 25,407 | 574 / 395 | 435 | 39 | 59 | 303 | 303 | 350 | 38.6 | 0.72 | 1.34 |
| medium.json 5 replicas | 8 (0 failed) | 48,436 | 33.0 | 0.681 | 15.3 | 269.7 | 3,433 | 2,621 / 1,919 | 463 | 654 / 407 | 1,131 / 669 | 227 | 367 (243) | 158 (63) | 610 (+8) | 2,028 (656) | 0 (0) | 26,188 | 595 / 353 | 705 | 28 | 170 | 394 | 394 | 492 | 92.7 | 1.03 | 1.78 |
| medium.json 10 replicas | 8 (0 failed) | 71,350 | 74.6 | 1.046 | 19.4 | 648.6 | 3,812 | 4,110 / 4,583 | 286 | 825 / 431 | 1,113 / 713 | 206 | 356 (145) | 160 (94) | 656 (+8) | 2,072 (576) | 0 (0) | 7,047 | 582 / 405 | 1,432 | 17 | 427 | 453 | 453 | 575 | 229.8 | 1.58 | 1.85 |

Recovery time per event class (engine wall, µs): mean / longest [events]

| file | restart | crash | rollback | import | save | backup |
|---|---|---|---|---|---|---|
| ci.json 3 replicas | 899 / 17,591 [82] | 236 / 1,170 [36] | 197 / 566 [18] | 152 / 1,589 [42] | 251 / 770 [26] | 91 / 201 [22] |
| ci.json 5 replicas | 396 / 1,229 [52] | 244 / 422 [35] | 112 / 279 [10] | 117 / 379 [33] | 204 / 433 [17] | 73 / 249 [12] |
| ci.json 10 replicas | 1,854 / 26,621 [32] | 1,464 / 21,811 [19] | 318 / 387 [6] | 136 / 422 [14] | 227 / 420 [7] | 77 / 252 [5] |
| medium.json 3 replicas | 2,067 / 12,522 [1,208] | 1,834 / 6,747 [693] | 837 / 3,888 [236] | 1,212 / 5,900 [571] | 1,041 / 5,590 [330] | 751 / 2,507 [177] |
| medium.json 5 replicas | 2,867 / 13,110 [1,131] | 2,522 / 10,457 [669] | 1,104 / 11,009 [227] | 1,661 / 13,963 [618] | 1,310 / 5,507 [367] | 1,239 / 14,289 [158] |
| medium.json 10 replicas | 2,878 / 21,979 [1,113] | 2,626 / 12,451 [713] | 978 / 4,125 [206] | 1,878 / 14,541 [664] | 1,348 / 14,062 [356] | 1,159 / 4,783 [160] |

# python3 tools/joint_summary.py evidence/g05/long_n3.json evidence/g05/long_n5.json evidence/g05/long_n10.json

Joint-fault layer measurements

| file | cases | steps | engine s | engine ms/step | engine peak MB | model+gen s | exchanges | fallback / incremental | regressed applies | lost / dup | restarts / crashes | rollbacks | saves (dropped) | backups (dropped) | imports (+device) | compactions (cert. refused) | campaigns (devices compacted) | tombstones reclaimed | trims / forgets | offline periods | convergence phases | max history / node | final tombstones / node | peak tombstones (any node) | peak cards (any node) | snapshot MB | reply MB | backup MB |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| long_n3.json all | 1 (0 failed) | 160,876 | 127.3 | 0.791 | 51.5 | 1,120.3 | 11,742 | 7,645 / 3,837 | 2,611 | 2,087 / 1,339 | 4,398 / 2,589 | 946 | 1,139 (1,132) | 623 (184) | 2,146 (+1) | 9,671 (2,650) | 81 (2,389) | 179,843 | 2,192 / 1,394 | 1,564 | 81 | 0 | 432 | 732 | 508 | 309.5 | 3.27 | 11.20 |
| long_n5.json all | 1 (0 failed) | 72,829 | 83.1 | 1.140 | 35.5 | 740.1 | 4,867 | 3,596 / 2,021 | 962 | 997 / 546 | 1,729 / 1,043 | 353 | 516 (502) | 222 (84) | 871 (+1) | 3,899 (1,058) | 33 (1,036) | 403,249 | 840 / 564 | 1,061 | 33 | 0 | 37 | 1,075 | 804 | 234.7 | 1.51 | 4.46 |
| long_n10.json all | 1 (0 failed) | 60,661 | 318.2 | 5.245 | 60.1 | 3,151.4 | 3,146 | 3,320 / 2,541 | 564 | 598 / 350 | 865 / 506 | 231 | 234 (209) | 107 (37) | 485 (+1) | 2,133 (534) | 17 (655) | 386,753 | 424 / 330 | 1,131 | 17 | 0 | 1 | 1,779 | 1,774 | 915.3 | 1.09 | 4.88 |

Recovery time per event class (engine wall, µs): mean / longest [events]

| file | restart | crash | rollback | import | save | backup |
|---|---|---|---|---|---|---|
| long_n3.json all | 4,098 / 18,388 [4,398] | 3,864 / 16,335 [2,589] | 2,305 / 8,952 [946] | 3,148 / 17,747 [2,147] | 1,879 / 11,483 [1,139] | 1,683 / 11,090 [623] |
| long_n5.json all | 4,494 / 17,517 [1,729] | 4,442 / 27,532 [1,043] | 2,560 / 14,415 [353] | 3,895 / 14,280 [872] | 2,211 / 7,203 [516] | 1,926 / 5,276 [222] |
| long_n10.json all | 10,858 / 66,194 [865] | 11,265 / 41,936 [506] | 4,904 / 21,354 [231] | 8,457 / 38,189 [486] | 4,762 / 18,117 [234] | 4,857 / 16,101 [107] |
