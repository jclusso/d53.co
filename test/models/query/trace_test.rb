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
    assert_equal :same_answered, consistency([{ 'serial' => 1 }, { 'serial' => 1 }], nameservers: 3)
    assert_equal :same_answered, consistency([{ 'serial' => 1 }, { 'problem' => 'timeout' }])
    assert_nil consistency([{ 'problem' => 'timeout' }])
    assert_equal :different, consistency([{ 'serial' => 1 }, { 'serial' => 2 }])
  end

  test 'only authoritative lookups have a trace' do
    assert_nil queries(:one).answer.trace
  end

  test 'lists a failed nameserver once' do
    step = step(
      'failures' => [{ 'server' => 'a', 'problem' => 'timeout' }],
      'versions' => [
        { 'server' => 'a', 'problem' => 'timeout' }, { 'server' => 'b', 'problem' => 'refused' },
        { 'server' => 'c', 'serial' => 1 }
      ]
    )
    assert_equal ['b'], step.version_failures.map(&:server)
  end

  private

  def step(attributes)
    defaults = { 'name' => 'a', 'zone' => 'a', 'nameservers' => ['ns'] }
    Query::Trace.new([defaults.merge(attributes)], type: 'A').steps.first
  end

  def consistency(versions, nameservers: 2)
    step('nameservers' => ['ns'] * nameservers, 'versions' => versions).consistency
  end
end
