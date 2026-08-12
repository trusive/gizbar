require "test_helper"

class BalanceTest < Minitest::Test
  def test_credit_balance_is_positive
    balance = build_balance(amount: BigDecimal("117665795.66"), credit_debit: :credit)

    assert_predicate balance, :credit?
    refute_predicate balance, :debit?
    assert_equal BigDecimal("117665795.66"), balance.signed_amount
  end

  def test_debit_balance_is_negative_because_the_account_is_overdrawn
    balance = build_balance(amount: BigDecimal("42.13"), credit_debit: :debit)

    assert_predicate balance, :debit?
    assert_equal BigDecimal("-42.13"), balance.signed_amount
  end

  def test_zero_balance_compares_equal_whichever_direction_it_carries
    credit = build_balance(amount: BigDecimal("0"), credit_debit: :credit)
    debit = build_balance(amount: BigDecimal("0"), credit_debit: :debit)

    assert_equal credit.signed_amount, debit.signed_amount
    assert_predicate debit.signed_amount, :zero?
  end

  def test_positional_construction_is_refused
    error = assert_raises(ArgumentError) do
      Gizbar::Balance.new(Date.new(2026, 7, 1), "PLN", BigDecimal("1"), :credit)
    end

    assert_match(/keyword arguments only/, error.message)
  end
end
