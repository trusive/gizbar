module Gizbar
  # Base class for everything this library raises. Consumers can rescue this one
  # class and be sure nothing else escapes.
  class Error < StandardError; end

  # The input could not be recognised as any format this library reads, or the
  # format was named explicitly and the input does not match it.
  class UnknownFormatError < Error; end

  # The format was recognised but the requested dialect is not registered.
  class UnknownDialectError < Error; end

  # The input is the right format but is structurally broken — a truncated file,
  # a statement with no closing balance, a field the format requires missing.
  class MalformedInputError < Error; end

  # Raised when a statement holds an amount in a currency other than its own.
  #
  # Statement totals add entries together, so an entry denominated in something
  # else would make them meaningless — and {Gizbar::Statement#balanced?} would
  # answer a question nobody asked. MT940 cannot produce this, because :61: has
  # no currency of its own and the backend copies the statement's onto every
  # entry. CAMT.053 can, which is why the check exists before that backend does.
  #
  # A converted payment is not this case: its booked amount is in the account's
  # currency, and what it was converted from belongs in
  # {Gizbar::Transaction#original_amount}. Reaching this error means a backend
  # put an unconverted amount where a booked one belongs.
  class CurrencyMismatchError < Error
    # @return [Gizbar::Statement]
    attr_reader :statement
    # @return [Array<Gizbar::Transaction>] the entries that do not belong
    attr_reader :offending

    def initialize(statement, offending)
      @statement = statement
      @offending = offending
      super(
        "Statement #{statement.number.inspect} is in #{statement.currency}, but " \
        "#{offending.size} of its #{statement.transactions.size} entries are in " \
        "#{offending.map(&:currency).uniq.sort.join(", ")}. Totals across currencies " \
        "are meaningless, so a booked amount must be in the statement's currency and " \
        "the amount before conversion belongs in original_amount."
      )
    end
  end

  # Raised when a statement's own arithmetic does not add up:
  #
  #   opening balance + sum of transactions != closing balance
  #
  # This means money was lost or misread, which in practice means a bug here, not
  # a cosmetic problem with the input. The whole parse fails rather than handing
  # back a statement that would quietly under- or over-book.
  #
  # The delta identifies the bug. A delta equal to one transaction's amount means
  # a transaction was dropped; a delta equal to twice an amount means its sign was
  # read backwards; a delta of a few units in the last decimal place means
  # something computed in floating point instead of BigDecimal.
  #
  # The statement is attached so it can be inspected without needing a second,
  # non-validating entry point.
  class UnbalancedStatementError < Error
    # @return [Gizbar::Statement] the statement that failed the check
    attr_reader :statement

    def initialize(statement)
      @statement = statement
      super(build_message(statement))
    end

    private

    def build_message(statement)
      "Statement #{statement.number.inspect} for #{statement.account_number.inspect} " \
        "does not balance: #{arithmetic(statement)} " \
        "(delta #{fmt(statement.balance_delta)} #{statement.currency})"
    end

    def arithmetic(statement)
      "opening #{fmt(statement.opening_balance.signed_amount)} " \
        "+ #{statement.transactions.size} transactions " \
        "(#{fmt(statement.credit_total)} C, #{fmt(statement.debit_total)} D) " \
        "= #{fmt(statement.computed_closing_amount)}, but the closing balance is " \
        "#{fmt(statement.closing_balance.signed_amount)}"
    end

    def fmt(decimal)
      decimal.to_s("F")
    end
  end
end
