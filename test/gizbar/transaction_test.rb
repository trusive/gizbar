require "test_helper"

class TransactionTest < Minitest::Test
  def test_amount_is_unsigned_and_direction_is_separate
    transaction = build_transaction(amount: "1230.00", credit_debit: :debit)

    assert_equal BigDecimal("1230.00"), transaction.amount
    assert_equal money("-1230.00"), transaction.signed_money
    assert_predicate transaction, :debit?
    refute_predicate transaction, :credit?
  end

  def test_credit_signs_positive
    transaction = build_transaction(amount: "1230.00", credit_debit: :credit)

    assert_equal money("1230.00"), transaction.signed_money
  end

  def test_positional_construction_is_refused
    error = assert_raises(ArgumentError) { Gizbar::Transaction.new(Date.new(2026, 7, 1)) }

    assert_match(/keyword arguments only/, error.message)
  end

  def test_with_copies_and_overrides
    original = build_transaction(amount: "10.00")
    copy = original.with(money: money("20.00"))

    assert_equal money("10.00"), original.money
    assert_equal money("20.00"), copy.money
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

  # Data members cannot be named with a question mark, so a boolean field reads
  # as a noun unless a predicate is spelled out beside it.
  def test_boolean_fields_have_predicates
    assert_predicate build_transaction(reversal: true), :reversal?
    refute_predicate build_transaction(reversal: false), :reversal?
    assert_predicate build_transaction(status: :booked), :booked?
    assert_predicate build_transaction(status: :pending), :pending?
    refute_predicate build_transaction(status: :pending), :booked?
  end
end
