require "bigdecimal"
require_relative "keyword_only"

module Gizbar
  # An amount and the currency it is in, which are never useful apart.
  #
  # Keeping them together is not tidiness. Two amounts in different currencies
  # cannot be added, and the only reliable way to prevent that is to make it
  # impossible to write rather than something a check has to catch. A statement's
  # own totals could be guarded — a caller summing entries themselves could not:
  #
  #   transactions.sum { |t| t.amount }   # with bare BigDecimals, adds PLN to EUR
  #   transactions.sum { |t| t.money }    # raises CurrencyMismatchError
  #
  # Direction is deliberately *not* in here. Both formats this library reads
  # state it categorically — MT940 writes C or D, CAMT.053 writes CRDT or DBIT —
  # and a sign cannot carry that faithfully: a real statement opens with
  # `:60F:D260701PLN0,00`, a debit balance of zero, and as a signed number that
  # is indistinguishable from a credit balance of zero. Direction stays an enum
  # on {Gizbar::Transaction} and {Gizbar::Balance}, which expose a signed Money
  # for arithmetic.
  #
  # Exchange rates are not in here either. A rate is a ratio between two
  # currencies, not an amount in one; it has no direction and cannot be summed.
  Money = Data.define(
    # @return [BigDecimal] never a Float, and never rounded to a currency's minor
    #   unit. MT940 does not say how many decimal places a currency has, so
    #   rounding to a guess would alter what the bank reported — and the balance
    #   check would then be verifying numbers this library invented.
    :amount,
    # @return [String] ISO 4217 code, e.g. "PLN"
    :currency
  ) do
    singleton_class.prepend(KeywordOnly)
    include Comparable

    # @param currency [String]
    # @return [Gizbar::Money] nothing, in a currency — so that an empty sum still
    #   knows what it is denominated in
    def self.zero(currency)
      new(amount: BigDecimal(0), currency: currency)
    end

    def +(other) = combine(other) { |a, b| a + b }

    def -(other) = combine(other) { |a, b| a - b }

    def -@ = with(amount: -amount)

    def abs = with(amount: amount.abs)

    def zero? = amount.zero?

    def positive? = amount.positive?

    def negative? = amount.negative?

    # Ordering across currencies is undefined, not false, so comparing raises.
    # @raise [Gizbar::CurrencyMismatchError]
    def <=>(other)
      return nil unless other.is_a?(Money)

      assert_same_currency!(other)
      amount <=> other.amount
    end

    # Equality is a question with an answer for any two values, unlike ordering,
    # so amounts in different currencies are simply unequal. Restored explicitly
    # because Comparable would otherwise route == through <=> and raise.
    def ==(other)
      other.is_a?(Money) && currency == other.currency && amount == other.amount
    end
    alias_method :eql?, :==

    def hash = [self.class, amount, currency].hash

    # Plain decimal notation. BigDecimal's own #to_s gives "0.126337e4", which is
    # correct and unreadable in a log line.
    def to_s = "#{amount.to_s("F")} #{currency}"

    def inspect = "#<Gizbar::Money #{self}>"

    private

    def combine(other)
      assert_same_currency!(other)
      with(amount: yield(amount, other.amount))
    end

    def assert_same_currency!(other)
      return if currency == other.currency

      raise CurrencyMismatchError.between(currency, other.currency)
    end
  end
end
