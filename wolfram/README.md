# LedgerForgeAccounts (Wolfram Language)

Micro-entity (FRS 105) accounts for a limited liability partnership, and its year-end close,
computed from a GnuCash book. One package, `LedgerForgeAccounts.wl`, with no entity in it:
account names, members, rates, periods and the year's judgements arrive in a configuration
`Association` kept by the consumer, as everywhere else in ledgerforge.

It needs Wolfram Language (`wolframscript`; the free Wolfram Engine is enough). Printing the
accounts needs [WeasyPrint](https://weasyprint.org) and Poppler (`pdfinfo`, `pdftotext`).

## What it does

| Function | Does |
|---|---|
| `LFLoadBook[file, closingPatterns]` | reads a GnuCash XML book, gzip or plain, read only |
| `LFFigures[book, cfg, start, end, months, prevEnd]` | the exact figures for one period: income statement, balance sheet, fixed assets, members' interests |
| `LFWriteJSON[file, figures]` | the figures as JSON, money to two decimal places |
| `LFCastDisplay[cur, prev]` | whole-pound figures for display that cast: every total is the sum of the lines printed above it |
| `LFFormat[x]` | `-` for nil, brackets for negatives, thousands separated |
| `LFStructuralTests`, `LFExpectedTests`, `LFCastTests`, `LFRunTests` | checks: the balance sheet balances, nothing unclassified, depreciation follows the rates; figures against expected values; the printed figures cast |
| `LFBuildHash[files]` | SHA-256 over the inputs, for naming the output |
| `LFRender[weasyprint, template, slots, html, pdf]` | fills an HTML template (slots in backticks) and prints the PDF, fetching nothing |
| `LFCheckPDF[pdf, pages, strings]` | the page count, and that every string (each figure) is in the PDF's text |
| `LFYearEndClose[book, start, end, cfg]` | writes a **new** book with the year-end transactions: depreciation, transfers to cost, a VAT write-off, balancing of members' loans, the closing of income and expenses (with GnuCash's `book_closing` slot), allocation to members' capital |

Dates are integers `yyyymmdd` (`LFFigures`) or strings `yyyy-mm-dd` (`LFYearEndClose`).
Money is exact (rationals from the book) until display.

### Conventions

- **Closing entries.** A period's activity leaves out transactions with the `book_closing`
  slot and those whose description matches `closingPatterns`, so a closed book still gives the
  period's income statement. Balances include everything.
- **Depreciation** is reducing balance: rate × months/12 × opening net book value. The tests
  check it; the close posts it.
- **Casting.** Where a figure appears twice (for example a fixed asset's closing value in the
  balance sheet and in the note), the movement line absorbs the rounding, and member columns
  are forced to their totals by largest remainder.
- **The close never writes to its input**, never overwrites a file, refuses a book already
  closed for that date (exit 8), and checks its output by reading it back.

## Configuration

See `tests/test_accounts.wl`, whose `$cfg` is a complete example for a fictional LLP, and the
comments in `LedgerForgeAccounts.wl` above `LFFigures` and `LFYearEndClose` for each key. In
short: the account (or accounts) behind each line of the accounts, the fixed assets and their
depreciation accounts and rates, the members with their loan and capital accounts and profit
shares, and for the close, the assets in posting order, the VAT write-off in pence, and whether
members' loans are balanced to their shares.

Expected figures for `LFExpectedTests` are data, kept with the books rather than in any repository:

```wolfram
<|"2026-03-31" -> <|"pl" -> <|"turnover" -> 5000.00, ...|>, "balanceSheet" -> <|...|>,
    "members" -> <|"ann" -> <|"close" -> 7464.77|>|>|>,
  "2025-03-31" -> <|"tolerance" -> <|"pl" -> 0.02|>, ...|>,
  "printed" -> <|"bs_netAssets" -> 14930|>|>
```

## Templates

`templates/llp_micro_entity_demo.html` is a two-page example showing the slot names:
`bs_*` and `bsp_*` (balance sheet, this period and prior), `pl_*` and `plp_*` (income statement),
`fa_<asset>_{open,add,dep,close}` and `fa_total_*` (fixed assets note), `m_<member>_{open,share,
withdrawals,loan,close}` and `m_total_*`, `oi_*` (members' other interests), plus whatever text
slots the consumer adds. A filing needs the entity's own wording, so a real template belongs
with the consumer.

## Tests

```bash
wolframscript -script wolfram/tests/test_accounts.wl
```

Builds a fictional LLP's book (Example Orchard LLP, two 12-month periods), closes each period
with `LFYearEndClose`, and checks the figures against values worked by hand from the
transactions (they are in the comments). With WeasyPrint installed (set `WEASYPRINT` if it is
not on `PATH`) it also renders the demo template and checks the PDF. Exit code 0 when all pass.
