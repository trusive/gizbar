require "test_helper"

class MoneyTest < Minitest::Test
  def pln(amount) = Gizbar::Money.new(amount: BigDecimal(amount), currency: "PLN")
  def eur(amount) = Gizbar::Money.new(amount: BigDecimal(amount), currency: "EUR")

  def test_adds_and_subtracts_within_a_currency
    assert_equal pln("1499.61"), pln("1263.37") + pln("236.24")
    assert_equal pln("1027.13"), pln("1263.37") - pln("236.24")
  end

  # The point of the type. A bare BigDecimal would have added these and returned
  # a number that means nothing, and no check anywhere would have noticed.
  def test_refuses_to_add_across_currencies
    error = assert_raises(Gizbar::CurrencyMismatchError) { pln("100") + eur("50") }

    assert_equal %w[PLN EUR], error.currencies
    assert_match(/Cannot combine PLN and EUR/, error.message)
  end

  def test_refuses_to_subtract_across_currencies
    assert_raises(Gizbar::CurrencyMismatchError) { pln("100") - eur("50") }
  end

  # Ordering across currencies has no answer, so it raises. Equality has one for
  # any two values, so it does not.
  def test_orders_within_a_currency_and_refuses_across
    assert_operator pln("100"), :>, pln("50")
    assert_equal [pln("1"), pln("2"), pln("3")], [pln("3"), pln("1"), pln("2")].sort
    assert_raises(Gizbar::CurrencyMismatchError) { pln("100") > eur("50") }
  end

  def test_amounts_in_different_currencies_are_simply_unequal
    refute_equal pln("100"), eur("100")
    refute_equal pln("100"), BigDecimal("100")
    assert_equal pln("100"), pln("100.00")
  end

  def test_equal_values_hash_alike
    assert_equal 1, [pln("100"), pln("100.00")].uniq.size
    assert_equal 2, [pln("100"), eur("100")].uniq.size
  end

  def test_negation_and_absolute_value
    assert_equal pln("-100"), -pln("100")
    assert_equal pln("100"), (-pln("100")).abs
    assert_predicate pln("100"), :positive?
    assert_predicate(-pln("100"), :negative?)
  end

  def test_zero_carries_a_currency_so_an_empty_sum_still_has_one
    assert_predicate Gizbar::Money.zero("PLN"), :zero?
    assert_equal "PLN", [].sum(Gizbar::Money.zero("PLN")).currency
  end

  # BigDecimal's own to_s gives "0.126337e4", which is right and unreadable.
  def test_prints_in_plain_decimal_notation
    assert_equal "1263.37 PLN", pln("1263.37").to_s
    assert_equal "paid 1263.37 PLN", "paid #{pln("1263.37")}"
  end

  # A statement parser reports what the bank wrote. Rounding to a currency's
  # minor unit would mean the balance check verifies numbers this library made
  # up — and MT940 never says how many decimal places a currency has anyway.
  def test_does_not_round_to_a_currencys_minor_unit
    assert_equal BigDecimal("1.235"), pln("1.235").amount
    assert_equal "1.235 PLN", pln("1.235").to_s
  end

  def test_arithmetic_is_exact
    tenths = Array.new(10) { pln("0.1") }

    assert_equal pln("1.0"), tenths.sum(Gizbar::Money.zero("PLN"))
  end

  def test_positional_construction_is_refused
    error = assert_raises(ArgumentError) { Gizbar::Money.new(BigDecimal("1"), "PLN") }

    assert_match(/keyword arguments only/, error.message)
  end
end
