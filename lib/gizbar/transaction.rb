require "bigdecimal"
require_relative "keyword_only"

module Gizbar
  # One booked entry on a statement, in the same shape whatever format it came
  # from.
  #
  # The field set is the union of what the supported formats can express, not
  # their intersection. A field a format does not carry is `nil`, and that `nil`
  # means "this format does not provide it" — which is not the same as "the bank
  # left it empty". The per-field documentation says which is which for the
  # formats currently read.
  #
  # Text fields are verbatim. Whatever the bank wrote is what comes back,
  # including the mid-word truncation and stray spaces that fixed-width formats
  # produce. {Gizbar::Normalize} tidies them up on demand; nothing in the parsing
  # path calls it, because the moment it did, "verbatim" would stop being true and
  # the audit trail would be gone.
  Transaction = Data.define(
    # @return [Date] value date — when the money counts for interest
    :date,
    # @return [Date] booking date — when the bank recorded it
    :entry_date,

    # @return [Gizbar::Money] always positive; direction lives in {#credit_debit}.
    #
    #   Always the *booked* amount — what the account was actually moved by — and
    #   therefore always in the account's own currency, so that totals across a
    #   statement can be added at all. MT940 has no per-transaction currency and
    #   the backend copies the statement's down; CAMT.053 has one per entry, and
    #   the backend takes the booked figure rather than the instructed one.
    :money,
    # @return [Symbol] :credit (money in) or :debit (money out)
    :credit_debit,

    # @return [Gizbar::Money, nil] what the payment was before conversion, when
    #   it was converted. nil when it was not, and nil for formats that do not
    #   say. This is where a foreign currency belongs — never in {#money}.
    :original_money,
    # @return [BigDecimal, nil] the rate applied, when the format supplies one.
    #   Not part of a Money: a rate is a ratio between two currencies rather than
    #   an amount in one, with no direction and nothing to sum.
    :exchange_rate,

    # @return [Symbol] :booked or :pending.
    #
    #   Only booked entries count towards a statement's totals and its balance
    #   check, because a pending one is by definition not in the closing balance
    #   yet. MT940 has no such notion and everything it carries is :booked;
    #   CAMT.053 can report both in the same statement, which is why the
    #   distinction is here before that backend is.
    :status,

    # @return [Symbol] what kind of operation this is, in a vocabulary that does
    #   not depend on the bank — :transfer, :fee, :transfer_vat and so on.
    #   {Gizbar::Dialects::MbankRetail::OPERATION_CODES} and its equivalents map
    #   each bank's codes onto it. An unrecognised code gives :unknown; it never
    #   raises, because a code list is always out of date somewhere.
    :operation,
    # @return [String, nil] the bank's own code, verbatim, e.g. "150"
    :operation_code,
    # @return [String, nil] why the payment was made, as a code the payer chose
    #   from a standard list rather than free text — ISO 20022's external purpose
    #   codes. mBank carries them on foreign transfers as a /PURP/ tag.
    :purpose_code,
    # @return [String, nil] the bank's own description of that code, verbatim.
    #   Often truncated by the format — mBank's retail MT940 allows 23 characters,
    #   so "PRZELEW WALUTOWY PRZYCHODZĄCY" arrives as "PRZELEW WALUTOWY PRZYCH".
    #   Provenance only; match on {#operation}.
    :operation_code_description,

    # @return [String, nil] the other party's name, verbatim.
    #   In mBank's retail MT940 this is a 54-character slot with no delimiter
    #   against the address, so it is frequently truncated mid-word and often
    #   already contains the start of the street. Weak as a matching key; prefer
    #   {#counterparty_iban}.
    :counterparty_name,
    # @return [String, nil] the other party's address, verbatim, with the same
    #   caveat in reverse: it can begin with the tail of the name.
    :counterparty_address,
    # @return [String, nil] the other party's account as an IBAN, or nil when the
    #   format gave nothing usable — a bank fee has no counterparty, and an
    #   inbound foreign transfer often carries no account at all.
    :counterparty_iban,

    # @return [String] what the payer typed in the title field, verbatim, with
    #   the format's line wrapping removed. Empty string when there was none.
    #   For payments carrying structured remittance data this still holds the
    #   structured text as written, so a fallback regex over it keeps working.
    :title,

    # @return [String, nil] invoice number, when the payment carried it as a
    #   structured field rather than as free text
    :invoice_number,
    # @return [String, nil] the payer's tax identifier, when carried structurally
    :payer_tax_id,
    # @return [Gizbar::Money, nil] the tax portion of the payment, when the
    #   payment declared one
    :vat_money,
    # @return [Hash{String=>String}] every structured remittance tag the dialect
    #   found, verbatim and unmapped, including ones this contract has no field
    #   for. Always a Hash, empty when there were none. This is what stops a bank
    #   adding a tag from being a silent data loss.
    :remittance_tags,

    # @return [String, nil] the bank's own reference for the entry
    :bank_reference,
    # @return [String, nil] the reference belonging to the account holder. MT940
    #   commonly fills this with the literal "NONREF", which the backends turn
    #   into nil.
    :customer_reference,
    # @return [String, nil] the identifier the payer's system put on the payment
    #   and which travels with it end to end, unchanged, through every bank that
    #   handles it.
    #
    #   MT940 has nothing equivalent, which is the whole reason
    #   {#idempotency_key} has to be derived. CAMT.053 carries it, and when it
    #   does the key can stop being heuristic.
    :end_to_end_id,
    # @return [String, nil] the direct debit authorisation this payment was
    #   collected under. mBank writes it as an /IDP/ tag.
    :mandate_reference,

    # @return [String] stable identifier for deduplicating repeated imports.
    #   Deterministic: the same entry in two overlapping files yields the same
    #   key. See {#idempotency_strategy} for how much to trust it.
    :idempotency_key,
    # @return [Symbol] :reference when the key is built from an identifier the
    #   bank guarantees, :content when it had to be derived from the entry's
    #   contents because no such identifier was present. A :content key can in
    #   principle collide between two genuinely distinct but identical entries.
    :idempotency_strategy,
    # @return [String, nil] equal across entries that are legs of one economic
    #   event, nil when the entry stands alone.
    #
    #   A Polish split payment arrives as two entries: the gross amount credited
    #   to the account, and the tax portion immediately debited to the holder's
    #   own tax account. They share a group key. The gross leg alone is the
    #   payment — do not add the legs together — and the tax leg is an internal
    #   sweep that should not be reconciled against anything.
    #
    #   A group can have one member: an import cut across two files may contain
    #   only one leg.
    :group_key,

    # @return [Boolean] true when the entry reverses an earlier one — MT940's
    #   RC/RD indicators, CAMT.053's reversal flag
    :reversal,

    # @return [Symbol] :mt940, :camt053, …
    :source_format,
    # @return [Symbol] :mbank_retail, :mbank_company_net, :generic, …
    :source_dialect,
    # @return [String] the version of this library that produced the entry, so a
    #   later change to a dialect can be told apart from a change at the bank
    :gizbar_version,
    # @return [String] the slice of the input this entry was built from, verbatim
    :raw
  ) do
    singleton_class.prepend(KeywordOnly)

    def credit? = credit_debit == :credit

    def debit? = credit_debit == :debit

    # Data members cannot be named with a question mark, so the predicates are
    # spelled out rather than left to read as nouns.
    def reversal? = reversal

    def booked? = status == :booked

    def pending? = status == :pending

    # @return [Gizbar::Money] positive for money in, negative for money out.
    #   Sum these rather than {#amount}: adding Money across currencies raises
    #   where adding BigDecimals would quietly produce a number meaning nothing.
    def signed_money = credit? ? money : -money

    # @return [BigDecimal] the booked amount, unsigned
    def amount = money.amount

    # @return [String] ISO 4217 code of the booked amount
    def currency = money.currency

    # @return [BigDecimal] positive for money in, negative for money out
    def signed_amount = signed_money.amount
  end
end
