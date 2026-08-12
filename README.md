# Gizbar

Reads bank statements and returns the same objects whatever the source format.

The name is Hebrew/Aramaic *gizbar*, from Old Persian *ganzabara*, "treasure
bearer" — a treasurer. It deliberately says nothing about MT940 or parsing: the
library is a semantic layer over several formats, not a parser for one of them.

```ruby
require "gizbar"

statements = Gizbar.parse(File.read("wyciag.sta"))

statements.each do |statement|
  statement.transactions.each do |entry|
    puts [entry.date, entry.signed_money, entry.counterparty_iban, entry.title].join("  ")
  end
end
```

Reading MT940 today, with dialects for mBank's retail export and for banks
nobody has written one for yet. CAMT.053 is next, and will not change the
contract.

## Installing

```ruby
gem "gizbar", git: "https://github.com/trusive/gizbar.git", tag: "v0.1.0"
```

Pin a tag, not a branch. `bundle update` on a branch pulls an unreviewed change
into whatever books your money.

## What comes back

`Gizbar.parse` returns an **array of statements**, one per statement in the
file — a month of daily exports concatenated into one download contains many —
and each statement holds its own entries.

```ruby
statement.account_iban      # "PL2210000001000000000000000001"
statement.period_start      # #<Date 2026-07-01>
statement.opening_balance   # #<Gizbar::Balance …>
statement.credit_total      # #<Gizbar::Money 9681.78 PLN>
statement.transactions      # [#<Gizbar::Transaction …>, …]
statement.balanced?         # true
```

The field set is the union of what the supported formats can express, not their
intersection. A field a format does not carry is `nil`, and that means "this
format does not provide it" rather than "the bank left it empty". Everything is
documented per field; `Gizbar::Transaction.members` lists them all.

Two things are worth knowing before using them.

**Every amount is a `Gizbar::Money`** — a `BigDecimal` and the currency it is
in, which are never useful apart. Adding across currencies raises instead of
returning a number that means nothing, and that holds for your arithmetic as
much as for the library's own:

```ruby
transactions.sum(Gizbar::Money.zero("PLN"), &:signed_money)   # safe
```

Amounts are never `Float` and never rounded to a currency's minor unit. Summing
498 entries of a real statement as `Float` leaves a residue of about `2.5e-12`,
enough to make the statement look unbalanced; and MT940 never says how many
decimal places a currency has, so rounding to a guess would mean the balance
check verifies numbers this library invented.

`money` is always the **booked** amount, in the account's own currency. A
converted payment keeps what it came from in `original_money`, with the rate
beside it in `exchange_rate` — a rate is a ratio between two currencies, not an
amount in one, so it is not part of a Money.

**Direction is not a sign.** Both formats state it categorically — MT940 writes
`C`/`D`, CAMT.053 writes `CRDT`/`DBIT` — so it lives in `credit_debit`, and
`signed_money` combines the two for arithmetic. Folding it into the sign would
lose real information: a statement can open with `:60F:D260701PLN0,00`, a debit
balance of zero, which as a signed number is indistinguishable from a credit
balance of zero.

`status` is `:booked` or `:pending`, and only booked entries count towards
totals and the balance check, because a pending one is not in the closing
balance yet.

For persistence, `amount` and `currency` remain on `Transaction` and `Balance`
as plain delegators, so a database column gets a `BigDecimal` and a `String`
without unwrapping anything.

**Text is verbatim.** Whatever the bank wrote is what comes back, including the
mid-word truncation and stray spaces that fixed-width formats produce.
`Gizbar::Normalize` tidies it on demand, and nothing in the parsing path calls
it — the moment it did, the stored data would stop being reproducible.

```ruby
Gizbar::Normalize.name("PRZYKŁAD  SPÓŁKA Z O.O. ")        # "przykład spółka z o.o."
Gizbar::Normalize.iban("pl22 1000 0001 0000 0000 0000 0000 01")  # "PL2210000001000000000000000001"
Gizbar::Normalize.valid_iban?("PL2210000001000000000000000001")  # true
```

## An unbalanced statement is an error, not a warning

Every statement is checked against its own arithmetic — opening balance, plus
the entries, equals closing balance — and a mismatch raises
`Gizbar::UnbalancedStatementError`. Nothing is returned.

That is deliberate. A mismatch means an entry was lost or its sign was misread,
and a caller booking payments against invoices is better off failing the import
than reconciling against numbers that are already wrong. The delta usually says
which bug it is: one entry's amount means an entry was dropped, twice an amount
means a sign was read backwards, a few units in the last decimal place means
something was computed in floating point.

```ruby
begin
  Gizbar.parse(content)
rescue Gizbar::UnbalancedStatementError => e
  e.statement.balance_delta   # how far out, as Gizbar::Money
  e.statement.transactions    # still there, for inspection
end
```

An unrecognised *description* is the opposite case and does not raise. Losing a
counterparty name is survivable in a way that losing an entry is not, so the
entry imports with its text intact and `statement.unparsed_count` reports how
many. A count that climbs off zero means the bank changed its format;
`unparsed_ratio` divides it by the entry count for reporting.

## Deduplicating repeated imports

`idempotency_key` is deterministic: the same entry in two overlapping downloads
produces the same key, so re-uploading a file or fetching an overlapping date
range does not double-book anything. Store it and reject what you have seen.

It hashes the account, value date, direction, amount, currency and the entry's
reference. The value date is in there so the key survives the bank restarting
its entry counter, whatever period it restarts over. The reference is used
rather than a hash of the description, because a bank re-exporting the same
entry with different padding would change that hash — which is exactly what an
overlapping download produces.

`idempotency_strategy` says how much to trust it: `:reference` when the bank
supplied an identifier, `:content` when there was none and the description had
to serve, in which case two genuinely distinct but identical entries could
collide.

## Split payment, and why not to add the two entries together

A Polish split payment arrives as **two entries**. The customer's gross payment
is credited to the account, then the bank immediately sweeps the tax portion to
the holder's own tax account as a separate debit. On a real statement that
accounted for 240 of 498 entries.

They share a `group_key`.

```ruby
statement.transaction_groups.each_value do |legs|
  payment = legs.find { |leg| leg.operation != :transfer_vat }
  payment.money            # #<Gizbar::Money 1263.37 PLN> — what the customer paid
  payment.invoice_number   # "FV 0002/2026"
  payment.payer_tax_id     # "1234567890"
end
```

**The gross leg alone is the payment.** Adding the legs together gives what was
retained after the sweep, not what the customer paid. The tax leg is a movement
between two of your own accounts and should not be reconciled against anything;
grouping exists mainly so it can be recognised and set aside.

`invoice_number` and `payer_tax_id` are worth reaching for before falling back
to a regex over `title`. On the statement this was written against they were
present, structured and exact on nearly half the entries — and they turn up on
ordinary incoming transfers too, where the payer sent the details but no tax was
moved. `remittance_tags` holds every tag found, including ones this contract has
no field for, so a tag the bank starts sending is something to notice rather
than something that was lost.

## Matching on names

Don't, if you can match on `counterparty_iban` instead.

mBank's retail MT940 gives the counterparty name a 54 character slot with no
delimiter against the address. On a real statement, 222 of 496 names already
contained a street or a postcode, and 108 were filled to the last character,
meaning they were cut mid-word. `counterparty_name` reports that faithfully
rather than guessing at a repair.

## Formats and dialects

Two independent axes. A format is MT940 or CAMT.053; a dialect is how one bank
fills the free-text description field. The same bank offers both formats and the
same format has many dialects, so they are not one concept.

Both are detected and both can be named:

```ruby
Gizbar.parse(content, format: :mt940, dialect: :mbank_retail, encoding: "Windows-1250")
```

Naming the dialect is worth doing on a statement with few entries — detection
reads structure, and two banks can look alike until there are several
descriptions to compare.

**Say what the encoding is.** It is never guessed. Character set detectors get
Polish diacritics wrong on short inputs, and the failure is silent: the file
parses and the names come out mangled. Input that is not valid UTF-8 and arrives
without `encoding:` raises rather than being guessed at.

| dialect | |
|---|---|
| `:mbank_retail` | mBank, "wyciągi dzienne i miesięczne w części detalicznej" |
| `:generic` | fallback — hands the description back whole, interprets nothing |

`:generic` is what makes an unrecognised bank a smaller problem than it looks.
The statement still imports, still balances and still deduplicates; only the
decomposition is missing, which buys time to write the dialect properly instead
of under pressure.

### Adding a bank

One class and one fixture. Nothing in the contracts, the backends or the other
dialects changes.

```ruby
module Gizbar
  module Dialects
    class PkoBp < Base
      self.dialect_name = :pko_bp

      def self.recognises?(details) = details.match?(/…/)   # structure, never content

      def call(details, context)
        blank_result(context).merge(title: …, counterparty_iban: …, parsed: true)
      end
    end
  end
end
```

Answer `recognises?` on structure — a separator, a keyword, a subfield marker —
and never on content, because content varies between two statements from the
same bank and structure does not. Never raise from `call`: report `parsed: false`
and let the entry import with its text intact.

## Fixtures

Every fixture in this repository is written by hand. The account numbers, tax
identifiers, names and amounts are invented; the field widths and separator
structure are real, because that is the only thing under test.

Statements from real accounts are production data and do not belong in version
control. `tmp/` is ignored for dropping them in while working.

## Development

```
bin/setup
bundle exec rake        # tests and RuboCop
bin/console
```

Ruby 3.3 or newer.

## Licence

MIT. See [LICENSE.txt](LICENSE.txt).
