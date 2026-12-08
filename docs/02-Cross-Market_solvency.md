# Cross-Market Solvency

Compound V2's Comptroller calculates account liquidity by comparing the collateral it recognizes with the account's total debt. It looks at every market the account has entered, applies each market's collateral factor to the supplied value, and returns either excess collateral (liquidity) or a deficit (shortfall). [Zealynx Academy](https://academy.zealynx.io/modules/compound-v2/comptroller-liquidity)

```text
Total Collateral = sum over all entered markets of:
    cTokenBalance * exchangeRate * oraclePrice * collateralFactor

Total Borrows = sum over all entered markets of:
    borrowBalance * oraclePrice
```

If total collateral exceeds total borrows, liquidity measures the account's remaining borrowing headroom. If total borrows exceed total collateral, shortfall measures the deficit and the account becomes eligible for liquidation. When the totals are equal, both liquidity and shortfall are zero.

## Worked example

Alice has entered the ETH, USDC, and DAI markets. She holds cETH and cUSDC and owes USDC and DAI. The example uses illustrative prices and rates expressed in token units, before Solidity's fixed-point scaling.

| Market | cToken balance | Exchange rate | Oracle price | Collateral factor | Borrow balance |
| --- | ---: | ---: | ---: | ---: | ---: |
| ETH | 100 cETH | 0.02 ETH per cETH | $2,000 per ETH | 75% | 0 ETH |
| USDC | 50,000 cUSDC | 0.02 USDC per cUSDC | $1 per USDC | 80% | 500 USDC |
| DAI | 0 cDAI | 0.02 DAI per cDAI | $1 per DAI | 75% | 2,500 DAI |

### Total collateral

For each market, multiply `cTokenBalance * exchangeRate * oraclePrice * collateralFactor`, then add the results. The exchange rate converts the cToken balance into underlying tokens. The oracle price converts that amount to dollars. The collateral factor determines how much of that dollar value counts toward Alice's borrowing limit.

- Alice's 100 cETH represents 2 ETH. At $2,000 per ETH, the supplied value is $4,000. At a 75% collateral factor, **$3,000** counts.
- Her 50,000 cUSDC represents 1,000 USDC. At $1 per USDC, the supplied value is $1,000. At an 80% collateral factor, **$800** counts.
- She holds 0 cDAI, so the DAI market contributes **$0** in collateral.

**Total collateral = $3,000 + $800 + $0 = $3,800.**

### Total borrows

For each market, multiply `borrowBalance * oraclePrice`, then add the results. The borrow balance is already denominated in the underlying token, so the oracle price gives the dollar value of the full amount owed.

- 0 ETH × $2,000 per ETH = **$0**.
- 500 USDC × $1 per USDC = **$500**.
- 2,500 DAI × $1 per DAI = **$2,500**.

**Total borrows = $0 + $500 + $2,500 = $3,000.** The USDC market contributes to both totals, with $800 in collateral value and $500 in debt.

### Liquidity and shortfall

Alice has **$800 in liquidity** ($3,800 − $3,000) and zero shortfall.

If the ETH oracle price falls to $1,400 with the other inputs held constant, her 2 ETH contributes $2,100 in collateral (2 × $1,400 × 75%). Total collateral falls to $2,900 while total borrows stay at $3,000. Alice now has zero liquidity and a **$100 shortfall** ($3,000 − $2,900).
