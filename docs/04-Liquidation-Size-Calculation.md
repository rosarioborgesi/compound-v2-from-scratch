# Liquidation Seize Calculation

When a liquidator repays part of a borrower's debt, the Comptroller calculates how many collateral cTokens to seize from the borrower. The liquidation incentive increases the value of the collateral seized above the value of the debt repaid.

$$
\mathrm{seizeTokens} =
\frac{\mathrm{repayAmount} \times \mathrm{liquidationIncentive} \times \mathrm{priceBorrowed}}
     {\mathrm{priceCollateral} \times \mathrm{exchangeRate}}
$$

## Worked example

Suppose a liquidator repays **100 USDC** on a position backed by **cETH**. The inputs below use ordinary token amounts and prices.

| Input | Example value |
| --- | ---: |
| `repayAmount` | 100 USDC |
| `priceBorrowed` | 1 USD per USDC |
| `liquidationIncentive` | 1.08 (8% increase) |
| `priceCollateral` | 2,000 USD per ETH |
| `exchangeRate` | 0.02 ETH per cETH |

First, convert the repayment to USD and apply the liquidation incentive.

$$
100\,\mathrm{USDC} \times \frac{1\,\mathrm{USD}}{1\,\mathrm{USDC}} \times 1.08
= 108\,\mathrm{USD}
$$

Divide by the ETH price to get the underlying collateral, then divide by the exchange rate to get the collateral cTokens.

$$
\frac{108\,\mathrm{USD}}{2{,}000\,\mathrm{USD}/\mathrm{ETH}} = 0.054\,\mathrm{ETH}
\qquad
\frac{0.054\,\mathrm{ETH}}{0.02\,\mathrm{ETH}/\mathrm{cETH}} = 2.7\,\mathrm{cETH}
$$

The protocol seizes **2.7 cETH**, worth **108 USD** at the assumed prices. The collateral market allocates its protocol share to reserves and credits the rest to the liquidator. [Compound v2 Comptroller documentation](https://docs.compound.finance/v2/comptroller/#liquidation-incentive)

[Zealynx Academy’s Comptroller Hooks lesson](https://academy.zealynx.io/modules/compound-v2/comptroller-hooks)
