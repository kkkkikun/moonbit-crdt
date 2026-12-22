# python3 tools/joint_summary.py evidence/g05/ci.json evidence/g05/medium.json --by-nodes

Joint-fault layer measurements

| file | cases | steps | engine s | engine ms/step | engine peak MB | model+gen s | exchanges | fallback / incremental | regressed applies | lost / dup | restarts / crashes | rollbacks | saves (dropped) | backups (dropped) | imports (+device) | compactions (cert. refused) | campaigns (devices compacted) | tombstones reclaimed | trims / forgets | offline periods | convergence phases | max history / node | final tombstones / node | peak tombstones (any node) | peak cards (any node) | snapshot MB | reply MB | backup MB |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| ci.json 3 replicas | 6 (0 failed) | 3,483 | 0.2 | 0.054 | 10.7 | 1.0 | 265 | 168 / 184 | 24 | 66 / 31 | 82 / 36 | 18 | 26 (2) | 22 (0) | 36 (+6) | 153 (41) | 0 (0) | 265 | 51 / 26 | 39 | 10 | 36 | 34 | 34 | 67 | 0.4 | 0.09 | 0.02 |
| ci.json 5 replicas | 4 (0 failed) | 3,258 | 0.2 | 0.065 | 10.7 | 1.1 | 232 | 224 / 318 | 5 | 46 / 34 | 52 / 35 | 10 | 17 (1) | 12 (1) | 29 (+4) | 103 (27) | 0 (0) | 102 | 36 / 26 | 41 | 7 | 19 | 22 | 22 | 44 | 0.7 | 0.07 | 0.01 |
| ci.json 10 replicas | 2 (0 failed) | 4,102 | 0.3 | 0.075 | 10.7 | 1.2 | 144 | 323 / 711 | 5 | 39 / 21 | 32 / 19 | 6 | 7 (0) | 5 (0) | 12 (+2) | 55 (8) | 0 (0) | 33 | 5 / 7 | 35 | 4 | 16 | 18 | 18 | 50 | 1.1 | 0.14 | 0.00 |
| medium.json 3 replicas | 8 (0 failed) | 41,539 | 29.6 | 0.714 | 12.2 | 243.9 | 3,001 | 2,008 / 1,154 | 618 | 614 / 360 | 1,208 / 693 | 236 | 330 (266) | 177 (57) | 563 (+8) | 1,925 (649) | 0 (0) | 25,407 | 574 / 395 | 435 | 39 | 59 | 303 | 303 | 350 | 38.6 | 0.72 | 1.34 |
| medium.json 5 replicas | 8 (0 failed) | 48,436 | 40.6 | 0.838 | 14.9 | 337.9 | 3,433 | 2,621 / 1,919 | 463 | 654 / 407 | 1,131 / 669 | 227 | 367 (243) | 158 (63) | 610 (+8) | 2,028 (656) | 0 (0) | 26,188 | 595 / 353 | 705 | 28 | 170 | 394 | 394 | 492 | 92.7 | 1.03 | 1.78 |
| medium.json 10 replicas | 8 (0 failed) | 71,350 | 78.8 | 1.104 | 19.5 | 673.0 | 3,812 | 4,110 / 4,583 | 286 | 825 / 431 | 1,113 / 713 | 206 | 356 (145) | 160 (94) | 656 (+8) | 2,072 (576) | 0 (0) | 7,047 | 582 / 405 | 1,432 | 17 | 427 | 453 | 453 | 575 | 229.8 | 1.58 | 1.85 |

Recovery time per event class (engine wall, µs): mean / longest [events]

| file | restart | crash | rollback | import | save | backup |
|---|---|---|---|---|---|---|
| ci.json 3 replicas | 349 / 1,084 [82] | 183 / 493 [36] | 143 / 404 [18] | 98 / 343 [42] | 212 / 572 [26] | 81 / 204 [22] |
| ci.json 5 replicas | 323 / 916 [52] | 212 / 662 [35] | 87 / 247 [10] | 92 / 295 [33] | 172 / 300 [17] | 59 / 159 [12] |
| ci.json 10 replicas | 286 / 676 [32] | 214 / 419 [19] | 210 / 247 [6] | 103 / 306 [14] | 179 / 315 [7] | 56 / 171 [5] |
| medium.json 3 replicas | 3,605 / 36,296 [1,208] | 3,448 / 51,159 [693] | 1,600 / 23,235 [236] | 1,922 / 28,353 [571] | 1,739 / 22,915 [330] | 1,168 / 16,892 [177] |
| medium.json 5 replicas | 3,532 / 22,443 [1,131] | 3,153 / 24,098 [669] | 1,245 / 5,414 [227] | 2,034 / 20,852 [618] | 1,536 / 6,096 [367] | 1,285 / 4,870 [158] |
| medium.json 10 replicas | 2,991 / 22,592 [1,113] | 2,738 / 15,902 [713] | 1,115 / 7,541 [206] | 1,942 / 9,956 [664] | 1,403 / 12,594 [356] | 1,199 / 4,554 [160] |

# python3 tools/joint_summary.py evidence/g05/long_n3.json evidence/g05/long_n5.json evidence/g05/long_n10.json

Joint-fault layer measurements

| file | cases | steps | engine s | engine ms/step | engine peak MB | model+gen s | exchanges | fallback / incremental | regressed applies | lost / dup | restarts / crashes | rollbacks | saves (dropped) | backups (dropped) | imports (+device) | compactions (cert. refused) | campaigns (devices compacted) | tombstones reclaimed | trims / forgets | offline periods | convergence phases | max history / node | final tombstones / node | peak tombstones (any node) | peak cards (any node) | snapshot MB | reply MB | backup MB |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| long_n3.json all | 1 (0 failed) | 162,131 | 125.6 | 0.775 | 55.7 | 1,219.6 | 11,930 | 7,864 / 3,744 | 2,707 | 2,215 / 1,378 | 4,389 / 2,673 | 973 | 1,189 (1,181) | 662 (217) | 2,295 (+1) | 9,997 (2,803) | 81 (2,538) | 181,988 | 2,161 / 1,343 | 1,576 | 81 | 0 | 240 | 505 | 476 | 278.3 | 3.13 | 10.75 |
| long_n5.json all | 1 (0 failed) | 74,502 | 84.2 | 1.130 | 40.8 | 888.6 | 5,256 | 3,853 / 2,147 | 1,055 | 1,015 / 650 | 1,670 / 1,105 | 405 | 529 (512) | 245 (87) | 905 (+1) | 4,013 (1,024) | 33 (1,070) | 377,416 | 871 / 625 | 1,086 | 33 | 0 | 29 | 1,603 | 785 | 217.4 | 1.26 | 4.64 |
| long_n10.json all | 1 (0 failed) | 56,129 | 171.6 | 3.058 | 46.8 | 1,898.7 | 3,248 | 3,292 / 2,635 | 570 | 710 / 411 | 869 / 573 | 198 | 237 (209) | 99 (51) | 483 (+1) | 2,167 (527) | 17 (653) | 257,701 | 459 / 275 | 1,030 | 17 | 0 | 10 | 1,548 | 1,212 | 507.9 | 1.23 | 2.40 |

Recovery time per event class (engine wall, µs): mean / longest [events]

| file | restart | crash | rollback | import | save | backup |
|---|---|---|---|---|---|---|
| long_n3.json all | 3,984 / 13,771 [4,389] | 3,776 / 14,959 [2,673] | 2,218 / 9,747 [973] | 3,179 / 14,043 [2,296] | 1,823 / 12,151 [1,189] | 1,658 / 10,730 [662] |
| long_n5.json all | 4,413 / 19,291 [1,670] | 4,317 / 17,067 [1,105] | 2,455 / 11,936 [405] | 3,639 / 13,996 [906] | 2,205 / 11,441 [529] | 2,047 / 13,977 [245] |
| long_n10.json all | 6,779 / 24,174 [869] | 6,698 / 22,697 [573] | 3,269 / 12,165 [198] | 4,819 / 25,799 [484] | 3,016 / 11,188 [237] | 2,510 / 8,457 [99] |
