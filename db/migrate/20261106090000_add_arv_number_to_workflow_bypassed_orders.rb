# frozen_string_literal: true

# ARV number of the patient the bypassed order belongs to; optional because not every test is an ART test
class AddArvNumberToWorkflowBypassedOrders < ActiveRecord::Migration[7.1]
  def up
    unless column_exists?(:workflow_bypassed_orders, :arv_number)
      add_column :workflow_bypassed_orders, :arv_number, :string, after: :receiving_lab
    end
    add_index :workflow_bypassed_orders, :arv_number unless index_exists?(:workflow_bypassed_orders, :arv_number)
  end

  def down
    remove_index :workflow_bypassed_orders, :arv_number if index_exists?(:workflow_bypassed_orders, :arv_number)
    remove_column :workflow_bypassed_orders, :arv_number if column_exists?(:workflow_bypassed_orders, :arv_number)
  end
end
