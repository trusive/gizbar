require "bigdecimal"
require_relative "keyword_only"
require_relative "money"

module Gizbar
  # One statement: an account, a period, the balances at each end of it, and the
  # entries in between.
  #
  # A single input file often holds several of these — a bank exporting daily
  # statements concatenates them into one download, and CAMT.053 repeats `<Stmt>`
  # the same way. {Gizbar.parse} therefore returns an array, and each statement
  # is checked on its own, because {#balanced?} is meaningless once entries from
  # different statements are mixed together.
  Statement = Data.define(
    # @return [String] the account as the statement writes it, verbatim
    :account_number,
    # @return [String, nil] the same account as an IBAN, or nil when what the
    #   statement carried was not one
    :account_iban,

    # @return [String, nil] the statement's own number. Not an identifier in
    #   every dialect — mBank's retail MT940 puts the period start date here.
    :number,
    # @return [String, nil] sequence within the number, for statements split
    #   across several files. nil when the dialect has no such concept.
    :sequence,

    # @return [String] ISO 4217 code for the account
    :currency,

    # @return [Gizbar::Balance] balance before the first entry
    :opening_balance,
    # @return [Gizbar::Balance] balance after the last entry
    :closing_balance,
    # @return [Gizbar::Balance, nil] funds actually available, which can differ
    #   from the closing balance when entries are booked ahead of value date.
    #   nil when the statement did not report one.
    :available_balance,

    # @return [Date] value date of the opening balance
    :period_start,
    # @return [Date] value date of the closing balance
    :period_end,

    # @return [Array<Gizbar::Transaction>] in the order the statement listed them
    :transactions,

    # @return [Symbol] :mt940, :camt053, …
    :source_format,
    # @return [Symbol] :mbank_retail, :mbank_company_net, :generic, …
    :source_dialect,
    # @return [String] the version of this library that produced the statement
    :gizbar_version,

    # @return [Integer] how many entries the dialect could not decompose and had
    #   to hand back raw.
    #
    #   Unlike an unbalanced statement, this is not an error: losing a
    #   counterparty name is survivable in a way that losing a transaction is
    #   not, so a description that makes no sense degrades rather than raises.
    #   It is a signal to watch — a count that climbs off zero means the bank
    #   changed its format.
    #
    #   A count rather than a ratio, so that `unparsed_count.zero?` is an exact
    #   question. {#unparsed_ratio} divides it for reporting, and is the only
    #   Float this contract produces.
    :unparsed_count,

    # @return [Boolean] true when this library flipped the two balance markers
    #   because the file's pair was inverted — see {#balances_inverted?} and
    #   `Gizbar.parse(correct_inverted_balances: true)`.
    #
    #   These balances are then this library's reading, not the bank's. Anything
    #   storing or showing them owes the reader that distinction.
    :balances_corrected,

    # @return [String] the slice of the input this statement was built from
    :raw
  ) do
    singleton_class.prepend(KeywordOnly)

    # Entries that moved the balance. A pending entry is not in the closing
    # balance yet, so counting it would break the one check that proves nothing
    # was lost.
    #
    # @return [Array<Gizbar::Transaction>]
    def booked_transactions
      transactions.select { |transaction| transaction.status == :booked }
    end

    # @return [Array<Gizbar::Transaction>] booked entries denominated in
    #   something other than the account's currency, which should never happen
    # @see Gizbar::CurrencyMismatchError
    def foreign_currency_transactions
      booked_transactions.reject { |transaction| transaction.currency == currency }
    end

    # @return [Gizbar::Money] nothing, in this statement's currency
    def zero
      Money.zero(currency)
    end

    # @return [Gizbar::Money] sum of everything credited to the account
    def credit_total
      sum_of(booked_transactions.select(&:credit?), &:money)
    end

    # @return [Gizbar::Money] sum of everything debited from the account
    def debit_total
      sum_of(booked_transactions.select(&:debit?), &:money)
    end

    # @return [Gizbar::Money] net movement over the period, signed
    def net_total
      sum_of(booked_transactions, &:signed_money)
    end

    # @return [Gizbar::Money] what the closing balance should be, from the
    #   opening balance and the entries alone
    def computed_closing
      opening_balance.signed_money + net_total
    end

    # @return [Gizbar::Money] zero when the statement adds up. Anything else says
    #   how much was lost or misread, which is usually enough to identify the
    #   cause: one transaction's amount means an entry was dropped, twice an
    #   amount means its sign was read backwards, and a few units in the last
    #   decimal place means something was computed in floating point.
    def balance_delta
      computed_closing - closing_balance.signed_money
    end

    # @return [Boolean] whether the statement's own arithmetic holds
    def balanced?
      balance_delta.zero?
    end

    # @return [Gizbar::Statement] the same statement with both balance markers
    #   turned round, which is what makes an inverted pair add up.
    #
    # Only ever reached through `Gizbar.parse(correct_inverted_balances: true)`,
    # and only on a statement that already contradicts itself. A sound statement
    # cannot arrive here: {#balances_inverted?} is false for every one of them.
    def with_balances_corrected
      with(
        opening_balance: opening_balance.inverted,
        closing_balance: closing_balance.inverted,
        balances_corrected: true
      )
    end

    # @return [Gizbar::Money] how far the balances say the account moved over
    #   the period, which on a sound statement is {#net_total}
    def claimed_movement
      closing_balance.signed_money - opening_balance.signed_money
    end

    # @return [Boolean] whether the balances move by the exact opposite of the
    #   entries.
    #
    # Worth singling out because it says which end is wrong. A delta of one
    # entry's amount means an entry was lost; this means every entry is
    # present and the pair of balances is wrong, so no amount of looking for a
    # missing transaction will find anything. Seen from a real mBank export
    # whose `:60F:`/`:62F:` markers disagreed with its own entries.
    #
    # It does not say which repair is right, because arithmetic cannot: both
    # balances carrying the wrong C/D marker, and the two being written into
    # each other's slots, negate the pair identically and produce different
    # balances. Only the bank can say which.
    def balances_inverted?
      !balanced? && claimed_movement == -net_total
    end

    # @return [Float] {#unparsed_count} over the number of entries, 0.0 on an
    #   empty statement
    def unparsed_ratio
      return 0.0 if transactions.empty?

      unparsed_count.fdiv(transactions.size)
    end

    # @return [Hash{String=>Array<Gizbar::Transaction>}] entries that belong to
    #   one economic event, keyed by {Gizbar::Transaction#group_key}. Entries
    #   with no group key are left out entirely — they stand alone by definition.
    def transaction_groups
      transactions.reject { |transaction| transaction.group_key.nil? }
                  .group_by(&:group_key)
    end

    private

    # @raise [Gizbar::CurrencyMismatchError] before any total is computed across
    #   amounts that cannot meaningfully be added
    def assert_single_currency!
      offending = foreign_currency_transactions
      raise CurrencyMismatchError.in_statement(self, offending) unless offending.empty?
    end

    # Every total goes through here, so the currency check cannot be forgotten
    # by whoever adds the next one.
    def sum_of(entries, &money)
      assert_single_currency!
      entries.sum(zero, &money)
    end
  end
end
