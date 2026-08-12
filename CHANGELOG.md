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
- MT940 backend over `cmxl`, loaded only when MT940 is read.
- `:mbank_retail` dialect: subfield decomposition, an operation code table
  generated from mBank's own list with description-based classification behind
  it, structured remittance tags, and `group_key` linking the two entries of a
  split payment.
- `:generic` dialect, so an unrecognised bank still imports and balances.
- `Transaction#idempotency_key` for deduplicating repeated and overlapping
  imports, with `idempotency_strategy` saying how much to trust it.
- `Gizbar::Normalize`, opt-in tidying that the parsing path never calls.
