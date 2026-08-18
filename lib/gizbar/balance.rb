require "bigdecimal"
require_relative "keyword_only"
require_relative "money"

module Gizbar
  # A balance as the statement reports it: a date, an amount, and a direction.
  #
  # The direction is kept out of the amount's sign rather than folded into it, so
  # that a value is never ambiguous about which convention it follows — and
  # because a sign cannot express what the formats say. A real statement opens
  # with `:60F:D260701PLN0,00`: a *debit* balance of zero, which as a signed
  # number is indistinguishable from a credit balance of zero.
  #
  # `:debit` means the account is overdrawn — the bank is owed — so a debit
  # balance has a negative {#signed_money}. That is the same convention as a
  # debit transaction, where money leaves the account.
  Balance = Data.define(
    # @return [Date] the date the balance applies to
    :date,
    # @return [Gizbar::Money] always positive; the direction lives in
    #   {#credit_debit}
    :money,
    # @return [Symbol] :credit or :debit
    :credit_debit
  ) do
    singleton_class.prepend(KeywordOnly)

    def credit? = credit_debit == :credit

    def debit? = credit_debit == :debit

    # @return [Gizbar::Money] positive when in credit, negative when overdrawn
    def signed_money = credit? ? money : -money

    # @return [BigDecimal] the amount, unsigned
    def amount = money.amount

    # @return [String] ISO 4217 code
    def currency = money.currency

    # @return [BigDecimal] positive when in credit, negative when overdrawn
    def signed_amount = signed_money.amount

    # @return [Gizbar::Balance] the same balance read the other way round, for a
    #   file whose markers are the wrong way round. The amount is untouched:
    #   only which side of the account it falls on changes.
    def inverted = with(credit_debit: credit? ? :debit : :credit)
  end
end
