require "test_helper"

class TransactionTest < Minitest::Test
  def test_amount_is_unsigned_and_direction_is_separate
    transaction = build_transaction(amount: BigDecimal("1230.00"), credit_debit: :debit)

    assert_equal BigDecimal("1230.00"), transaction.amount
    assert_equal BigDecimal("-1230.00"), transaction.signed_amount
    assert_predicate transaction, :debit?
    refute_predicate transaction, :credit?
  end

  def test_credit_signs_positive
    transaction = build_transaction(amount: BigDecimal("1230.00"), credit_debit: :credit)

    assert_equal BigDecimal("1230.00"), transaction.signed_amount
  end

  def test_positional_construction_is_refused
    error = assert_raises(ArgumentError) { Gizbar::Transaction.new(Date.new(2026, 7, 1)) }

    assert_match(/keyword arguments only/, error.message)
  end

  def test_with_copies_and_overrides
    original = build_transaction(amount: BigDecimal("10.00"))
    copy = original.with(amount: BigDecimal("20.00"))

    assert_equal BigDecimal("10.00"), original.amount
    assert_equal BigDecimal("20.00"), copy.amount
    assert_equal original.idempotency_key, copy.idempotency_key
  end

  # Adding a nullable field has to stay a minor release. Anything that iterates
  # the members rather than naming them keeps working when one appears, so this
  # guards the shape of the contract rather than its contents.
  def test_every_field_is_reachable_by_name
    transaction = build_transaction

    Gizbar::Transaction.members.each do |field|
      assert_respond_to transaction, field
    end
  end
end
