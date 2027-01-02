require 'test_helper'

class Query::TraceTest < ActiveSupport::TestCase
  test 'marks the step where an alias starts a new name' do
    trace = Query::Trace.new(
      [{ 'name' => 'a', 'zone' => '.' }, { 'name' => 'a', 'zone' => 'b' }, { 'name' => 'c', 'zone' => 'd' }],
      type: 'A'
    )
    assert_equal [false, false, true], trace.steps.map(&:renamed?)
    assert_equal 'd', trace.last_zone
  end

  test 'compares the versions nameservers hold' do
    assert_nil consistency([])
    assert_equal :same, consistency([{ 'serial' => 1 }, { 'serial' => 1 }])
    assert_equal :same_checked, consistency([{ 'serial' => 1 }, { 'serial' => 1 }], nameservers: 3)
    assert_equal :problem, consistency([{ 'serial' => 1 }, { 'problem' => 'timeout' }])
    assert_equal :different, consistency([{ 'serial' => 1 }, { 'serial' => 2 }])
  end

  test 'only authoritative lookups have a trace' do
    assert_nil queries(:one).answer.trace
  end

  private

  def consistency(versions, nameservers: 2)
    step = { 'name' => 'a', 'zone' => 'a', 'nameservers' => ['ns'] * nameservers, 'versions' => versions }
    Query::Trace.new([step], type: 'A').steps.first.consistency
  end
end
