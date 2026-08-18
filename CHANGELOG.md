# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

`Gizbar::Statement` and `Gizbar::Transaction` are the public API. Changing the
meaning of an existing field is a major release, adding a nullable field is a
minor one, and a new dialect or a regex correction is a patch as long as it does
not change values already returned.

## [Unreleased]

### Added

- `Gizbar.parse`, returning one `Gizbar::Statement` per statement in the input.
- `Gizbar::Statement`, `Gizbar::Transaction` and `Gizbar::Balance`: one shape for
  every format, amounts as `BigDecimal`, text verbatim, keyword construction
  only.
- `Statement#balanced?` and `Gizbar::UnbalancedStatementError`, raised rather
  than warned so a statement that lost an entry cannot be booked.
- `Statement#claimed_movement` and `Statement#balances_inverted?`, separating a
  statement whose balances move the opposite way to its entries from one that
  lost an entry. `UnbalancedStatementError` says which it is looking at, because
  the two send an operator looking in different places.
- MT940 backend over `cmxl`, loaded only when MT940 is read.
- `:mbank_retail` dialect: subfield decomposition, an operation code table
  generated from mBank's own list with description-based classification behind
  it, structured remittance tags, and `group_key` linking the two entries of a
  split payment.
- `:generic` dialect, so an unrecognised bank still imports and balances.
- `Transaction#idempotency_key` for deduplicating repeated and overlapping
  imports, with `idempotency_strategy` saying how much to trust it.
- `Gizbar::Normalize`, opt-in tidying that the parsing path never calls.
- `Statement#unparsed_count`, an exact count, with `#unparsed_ratio` derived
  from it — the only Float the contract produces.
- `Transaction#reversal?`, `#booked?` and `#pending?`, since a Data member
  cannot be named with a question mark.
- `Gizbar::Money`: an amount and its currency, which are never useful apart.
  Combining across currencies raises rather than returning a number that means
  nothing, in a caller's arithmetic as much as in this library's. Amounts are
  never rounded to a currency's minor unit. `Transaction` and `Balance` carry
  `#money`, keeping `#amount` and `#currency` as delegators; `Statement` totals
  and `#balance_delta` return Money.
- `Transaction#original_money` and `#exchange_rate` for a payment that was
  converted, so `#money` can stay the booked amount in the account's currency
  and totals stay addable.
- `Transaction#status` (`:booked` / `:pending`), with `Statement` totals and
  `#balanced?` counting only booked entries.
- `Gizbar::CurrencyMismatchError`, raised instead of adding amounts in different
  currencies together.
- `Transaction#purpose_code`, `#mandate_reference` and `#end_to_end_id`. The
  first two are read from mBank's `/PURP/` and `/IDP/` tags today; the third
  waits for a format that supplies one.

- `Gizbar.parse(correct_inverted_balances: true)`, opt-in, for a statement whose
  two balances move by the exact opposite of its entries. It reads their C/D
  markers the other way round so the statement adds up, sets
  `Statement#balances_corrected`, and never touches the entries. Off by default,
  because it is this library deciding what a bank meant; it can only fire on a
  file that already contradicts itself, and a delta that is anything other than
  twice the net movement still fails. Written for mBank's retail export, which
  writes `D` where an account is in funds and `C` where it is overdrawn.
- `Statement#balances_corrected`, so a caller can tell a balance this library
  reinterpreted from one the bank sent.

### Fixed

- MT940 reversals moved money the wrong way. The letter in `RC`/`RD` names the
  entry being undone, not the direction of this one: undoing a credit takes the
  money back out, undoing a debit puts it back in. cmxl reads the mark by
  substring and answers `RC` as a credit, which booked a refund as an incoming
  payment - money already returned to the customer, offered to settle an
  invoice. `Statement#balanced?` caught it as twice the reversed amount rather
  than letting it through, so no statement carrying one was ever imported.
