require "bigdecimal"
require_relative "keyword_only"

module Gizbar
  # A balance as the statement reports it: a date, a currency, an unsigned amount
  # and a direction.
  #
  # The direction is kept separate from the amount rather than folded into its
  # sign, so that a value is never ambiguous about which convention it follows.
  # Use {#signed_amount} for arithmetic.
  #
  # `:debit` means the account is overdrawn — the bank is owed — so a debit
  # balance has a negative {#signed_amount}. That is the same convention as a
  # debit transaction, where money leaves the account.
  Balance = Data.define(
    # @return [Date] the date the balance applies to
    :date,
    # @return [String] ISO 4217 code, e.g. "PLN"
    :currency,
    # @return [BigDecimal] always positive; the direction lives in {#credit_debit}
    :amount,
    # @return [Symbol] :credit or :debit
    :credit_debit
  ) do
    singleton_class.prepend(KeywordOnly)

    def credit? = credit_debit == :credit

    def debit? = credit_debit == :debit

    # @return [BigDecimal] positive when in credit, negative when overdrawn
    def signed_amount = credit? ? amount : -amount
  end
end
