# Core Concepts

## Exchange rate

The exchange rate answers the question: how much underlying does 1 cToken represent right now?

```math
\text{Exchange rate} = \frac{\text{Underlying tokens represented}}{\text{Number of cTokens}}
```

Suppose 100 cDAI represent 50 DAI.

```math
\frac{50\ \text{DAI}}{100\ \text{cDAI}} = 0.5\ \text{DAI per cDAI}
```

When you supply 1,000 DAI to Compound, you do not get an IOU for 1,000 DAI. You get cDAI tokens. These cToken shares represent your proportional claim on the pool, exactly like Uniswap V2 LP tokens represent your share of a liquidity pool.

For a market with cTokens in circulation, the exchange rate gives the amount of underlying asset per cToken.

```math
\text{Exchange rate} = \frac{\mathtt{totalCash} + \mathtt{totalBorrows} - \mathtt{totalReserves}}{\mathtt{totalSupply}}
```

When no cTokens are in circulation, Compound uses the market’s configured initial exchange rate.

Imagine you deposit 100 USDC into Compound and receive 100 cUSDC. To keep the math simple, assume the market starts at 1 cUSDC = 1 USDC.

| What happens | USDC in the pool (`totalCash`) | USDC borrowers owe (`totalBorrows`) | USDC set aside for reserves (`totalReserves`) | cUSDC in circulation (`totalSupply`) |
| --- | ---: | ---: | ---: | ---: |
| Everyone deposits a total of 1,000 USDC | 1,000 | 0 | 0 | 1,000 |
| Someone borrows 600 USDC | 400 | 600 | 0 | 1,000 |
| The borrower accrues 60 USDC in interest, with 6 going to reserves | 400 | 660 | 6 | 1,000 |

When someone borrows 600 USDC, the exchange rate stays at 1 USDC per cUSDC. The pool has 600 less in cash, and borrowers owe it 600 more.

Once interest accrues, the exchange rate rises.

```math
\frac{400 + 660 - 6}{1{,}000} = 1.054 \text{ USDC per cUSDC}
```

You still hold 100 cUSDC, and they’re now worth 105.40 USDC. Your balance stayed the same. Each cUSDC is worth more because it now represents a share of the interest borrowers owe, after subtracting the protocol’s reserves.

## Interest Rate Mechanics

Compound uses a Jump Rate Model for interest rates. The model defines a "kink" in the rate curve, typically at 80% utilization. Below the kink, the borrow rate increases linearly but gently. Above the kink, the rate spikes sharply. This creates a strong incentive for the market to stay below the kink: borrowing becomes very expensive above 80% utilization, which encourages repayments and new deposits.

### Supply Rate

The supply rate reflects the share of borrower interest that goes to suppliers, spread across the entire pool.

```math
\mathtt{supplyRate} = \mathtt{borrowRate} \times \mathtt{utilizationRate} \times (1 - \mathtt{reserveFactor})
```

Both examples start with a 1,000 USDC pool, zero accumulated reserves, and a 10% reserve factor. Compound V2 calculates rates per block. These examples use simple annualized rates to make the arithmetic easier.

#### Example 1 — 600 USDC borrowed

The pool has 400 USDC in cash and 600 USDC on loan, so utilization is 60%. At a 10% borrow rate, borrowers accrue 60 USDC in annualized interest. Of that, 6 USDC goes to reserves and 54 USDC goes to suppliers. Spread across the 1,000 USDC pool, that gives a **5.4% supply rate**.

```math
10\% \times 60\% \times (1 - 10\%) = 5.4\%
```

#### Example 2 — 900 USDC borrowed

The pool now has 100 USDC in cash and 900 USDC on loan, so utilization is 90%. Suppose that puts the market above its kink and the borrow rate rises to 20%. Borrowers accrue 180 USDC in annualized interest. Of that, 18 USDC goes to reserves and 162 USDC goes to suppliers, giving a **16.2% supply rate**.

```math
20\% \times 90\% \times (1 - 10\%) = 16.2\%
```

### Borrow Interest Accrual

Interest accrues lazily. The protocol does not update every borrower's balance every block. Instead, it maintains a global `borrowIndex` that grows each time `accrueInterest()` is called. Each borrower stores a snapshot of the `borrowIndex` from their last interaction. 

```solidty
struct BorrowSnapshot {
    uint256 principal;      // Borrow balance at last interaction
    uint256 interestIndex;  // borrowIndex at last interaction
}
```


The protocol uses that snapshot to compute their current balance on demand.

```math
\mathtt{currentBorrow} = \mathtt{snapshot.principal} \times \frac{\mathtt{currentBorrowIndex}}{\mathtt{snapshot.interestIndex}}
```

This is the same pattern as Uniswap V2's cumulative price oracle: store a running accumulator, compute differences on demand.

The key is the ratio `currentBorrowIndex / snapshot.interestIndex`. It tells you how much the debt has grown since the borrower’s balance was last recorded. `snapshot.principal` is the balance recorded at that point.

Suppose the market’s borrow index is 1.32 today. Two borrowers each had 100 USDC recorded in their snapshots, but at different times.

#### Example 1 — Balance recorded at index 1.00

```math
100 \times \frac{1.32}{1.00} = 132\text{ USDC}
```

The index grew by 32% since the snapshot, so the borrower owes 132 USDC.

#### Example 2 — Balance recorded later, at index 1.20

```math
100 \times \frac{1.32}{1.20} = 110\text{ USDC}
```

The index grew by 10% since this snapshot, so the borrower owes 110 USDC.

Both borrowers use the same current index. Dividing by each borrower’s saved index applies only the growth that happened after their balance was recorded.

## Utilization Rate

Utilization compares what borrowers owe with the total value backing suppliers’ cTokens.

```math
\mathtt{utilizationRate} = \frac{\mathtt{borrows}}{\mathtt{cash} + \mathtt{borrows} - \mathtt{reserves}}
```

- `cash` is the underlying tokens held by the cToken contract.
- `borrows` is the total amount borrowers owe, including accrued interest.
- `reserves` is the amount set aside for the protocol.

The denominator includes the suppliers’ share of accrued interest. If `borrows` is zero, utilization is zero.

### Example 1 — 600 USDC borrowed from a 1,000 USDC pool

The market now holds 400 USDC in cash, borrowers owe 600 USDC, and reserves are 0.

```math
\text{Utilization} = \frac{600}{400 + 600 - 0} = \frac{600}{1{,}000} = \mathbf{60\%}
```

### Example 2 — The same loan accrues 60 USDC in interest

The borrower now owes 660 USDC. Cash stays at 400 USDC because no repayment has happened. With a 10% reserve factor, 6 USDC of the accrued interest goes to reserves, and 54 USDC increases the value backing suppliers’ cTokens.

```math
\text{Utilization} = \frac{660}{400 + 660 - 6} = \frac{660}{1{,}054} \approx \mathbf{62.62\%}
```

## The Rate Formulas

### Borrow Rate

The two parts of the borrow rate curve meet at the kink. The examples below use an **80% kink**, a **2% base rate**, a **10% multiplier**, and a **100% jump multiplier**. Compound V2 calculates rates per block. The example inputs and results are annualized.

#### At or below the kink

The regular multiplier applies to the full utilization rate.

```math
\mathtt{borrowRate} = \mathtt{baseRate} + \mathtt{multiplier} \times \mathtt{utilization}
```

At **60% utilization**, the borrow rate is **8%**.

```math
2\% + 10\% \times 0.60 = 2\% + 6\% = \mathbf{8\%}
```

#### Above the kink

Start with the borrow rate at the kink, then apply the jump multiplier to the utilization above it.

```math
\begin{aligned}
\mathtt{borrowRate} &= \mathtt{baseRate} + \mathtt{multiplier} \times \mathtt{kink} \\
&\quad + \mathtt{jumpMultiplier} \times (\mathtt{utilization} - \mathtt{kink})
\end{aligned}
```

The rate at the kink is 10%. At **90% utilization**, the jump multiplier adds 10 percentage points, bringing the borrow rate to **20%**.

```math
\begin{aligned}
\mathtt{borrowRate} &= 2\% + 10\% \times 0.80 + 100\% \times (0.90 - 0.80) \\
&= 10\% + 10\% = \mathbf{20\%}
\end{aligned}
```

### Supply Rate

The borrowed portion of the pool earns interest. The reserve factor determines how much of that interest goes to the protocol, and suppliers receive the rest.

```math
\mathtt{supplyRate} = \mathtt{borrowRate} \times (1 - \mathtt{reserveFactor}) \times \mathtt{utilizationRate}
```

At **80% utilization** with a **10% reserve factor**, the supply rate is **72% of the borrow rate**.

```math
\mathtt{supplyRate} = \mathtt{borrowRate} \times 0.90 \times 0.80 = \mathtt{borrowRate} \times 0.72
```

### Rates by Utilization

![Annualized borrow and supply rates from 0% to 100% utilization. The borrow rate stays above the supply rate, and both rise more steeply after the 80% kink.](../images/utilization-rates.svg)

The graph uses the borrow-rate parameters above and a 10% reserve factor. At the 80% kink, the borrow rate is **10%** and the supply rate is **7.2%**.
