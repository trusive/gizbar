require "test_helper"

class UnbalancedStatementErrorTest < Minitest::Test
  def setup
    @statement = build_statement(
      opening_balance: build_balance(amount: BigDecimal("0"), credit_debit: :credit),
      closing_balance: build_balance(amount: BigDecimal("150.00"), credit_debit: :credit),
      transactions: [build_transaction(amount: BigDecimal("100.00"), credit_debit: :credit)]
    )
    @error = Gizbar::UnbalancedStatementError.new(@statement)
  end

  def test_carries_the_statement_so_it_can_be_inspected
    assert_same @statement, @error.statement
  end

  def test_message_names_the_account_and_the_delta
    assert_match(/PL2210000001000000000000000001/, @error.message)
    assert_match(/delta -50.0 PLN/, @error.message)
    assert_match(/1 transactions/, @error.message)
  end

  def test_is_rescuable_as_a_gizbar_error
    assert_kind_of Gizbar::Error, @error
  end
end
