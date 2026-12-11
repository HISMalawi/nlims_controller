# frozen_string_literal: true

# Log of samples that were processed without going through the NLIMS order workflow
# (no order was ever created in specimen), so they can still be accounted for.
class CreateWorkflowBypassedOrders < ActiveRecord::Migration[7.1]
  def up
    unless table_exists?(:workflow_bypassed_orders)
      create_table :workflow_bypassed_orders do |t|
        t.string :tracking_number, null: false
        t.datetime :ordered_at, null: false
        t.string :specimen_type, null: false
        t.string :test_type, null: false
        t.string :ordering_facility, null: false
        t.string :ordered_by, null: false
        t.string :receiving_lab, null: false
        t.timestamps
      end
    end

    add_index_unless_exists :tracking_number, unique: true
    %i[ordered_at specimen_type test_type ordering_facility ordered_by receiving_lab].each do |column|
      add_index_unless_exists column
    end
    add_index_unless_exists %i[ordered_at ordering_facility],
                            name: 'index_workflow_bypassed_orders_on_ordered_at_and_facility'
  end

  def down
    drop_table :workflow_bypassed_orders if table_exists?(:workflow_bypassed_orders)
  end

  private

  def add_index_unless_exists(columns, **options)
    exists = if options[:name]
               index_exists?(:workflow_bypassed_orders, nil, name: options[:name])
             else
               index_exists?(:workflow_bypassed_orders, columns)
             end
    add_index :workflow_bypassed_orders, columns, **options unless exists
  end
end
