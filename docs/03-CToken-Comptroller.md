# CToken - Comptroller
Every CToken operation follows the same flow: call the Comptroller's xxxAllowed() hook, require it returns 0, then execute. This is a policy injection pattern. The CToken handles the token mechanics (balances, transfers). The Comptroller handles the risk checks (solvency, market listing, close factor).

This separation has a major advantage: you can upgrade risk logic without touching token contracts. Compound's governance has changed risk parameters many times without redeploying a single CToken. The CToken always delegates to whatever Comptroller it points to.