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
    # @return [Array<String>] the currencies that could not be combined
    attr_reader :currencies
    # @return [Gizbar::Statement, nil] set when the mismatch was found in a
    #   statement rather than in a single arithmetic operation
    attr_reader :statement
    # @return [Array<Gizbar::Transaction>] the entries that do not belong
    attr_reader :offending

    def initialize(message, currencies: [], statement: nil, offending: [])
      @currencies = currencies
      @statement = statement
      @offending = offending
      super(message)
    end

    # Two amounts that cannot be combined.
    def self.between(one, other)
      new(
        "Cannot combine #{one} and #{other}. Converting between currencies is a " \
        "decision about rates and rounding that a statement parser has no business " \
        "making silently.",
        currencies: [one, other]
      )
    end

    # A statement holding entries denominated in something other than its own
    # currency.
    def self.in_statement(statement, offending)
      others = offending.map(&:currency).uniq.sort

      new(
        "Statement #{statement.number.inspect} is in #{statement.currency}, but " \
        "#{offending.size} of its #{statement.transactions.size} entries are in " \
        "#{others.join(", ")}. A booked amount must be in the statement's currency; " \
        "what a payment was converted from belongs in original_money.",
        currencies: [statement.currency, *others], statement: statement, offending: offending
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
  # A delta of twice the *net movement* is a different animal, and the message
  # says so: every entry is present and the two balances are wrong. See
  # {Gizbar::Statement#balances_inverted?}.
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
        "does not balance: #{arithmetic(statement)} (delta #{statement.balance_delta})" \
        "#{inverted_note(statement)}"
    end

    # Naming the case is worth a sentence, because the obvious reading of a
    # large delta - an entry went missing - sends someone looking through
    # thousands of them for one that is not there.
    def inverted_note(statement)
      return "" unless statement.balances_inverted?

      ". The balances move by exactly the opposite of the entries, so every entry is " \
        "present and the pair of balances is wrong: either both C/D markers are " \
        "inverted, or the two balances were written into each other's slots. Which " \
        "of the two it is does not follow from the arithmetic - ask the bank"
    end

    def arithmetic(statement)
      "opening #{statement.opening_balance.signed_money} " \
        "+ #{statement.booked_transactions.size} transactions " \
        "(#{statement.credit_total} in, #{statement.debit_total} out) " \
        "= #{statement.computed_closing}, but the closing balance is " \
        "#{statement.closing_balance.signed_money}"
    end
  end
end
