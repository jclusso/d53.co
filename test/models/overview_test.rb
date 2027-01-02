require 'test_helper'

# == Schema Information
#
# Table name: query_groups
#
#  id         :uuid             not null, primary key
#  domain     :string           not null
#  duration   :integer
#  kind       :string           not null
#  server     :string
#  type       :string
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  session_id :string
#
# Indexes
#
#  index_query_groups_on_session_id_and_created_at  (session_id,created_at DESC)
#
class OverviewTest < ActiveSupport::TestCase
  test 'looks up every common type and saves them together' do
    overview = look_up('d53.co')

    assert_equal 'd53.co', overview.domain
    assert_equal 'Cloudflare', overview.server
    assert_equal 'mine', overview.session_id
    assert_equal Overview::TYPES, overview.reload.answers.map(&:type)
    assert_equal %w[mine], overview.queries.map(&:session_id).uniq
    assert_equal %w[1.1.1.1], overview.queries.map(&:server_ip).uniq
    assert_equal(
      'ns1.opticgrid.com',
      overview.answers.find { |answer| answer.type == 'NS' }.records.first.target
    )
  end

  test 'looks up just the PTR record of an address' do
    overview = look_up('8.8.4.4')
    assert_equal %w[PTR], overview.answers.map(&:type)
    assert_equal 'dns.google', overview.answers.first.records.first.target
  end

  test 'keeps the other answers when one lookup fails' do
    respond = ->(type, _) {
      raise Dnsruby::ResolvTimeout if type == 'MX'
      raise 'unexpected' if type == 'TXT'

      dns_answer('d53.co', type)
    }
    overview = with_dns_response(respond) { look_up('d53.co') }

    assert_equal(
      { timeout: %w[MX], error: %w[TXT] },
      overview.failures.transform_values { |answers| answers.map(&:type) }
    )
    assert_equal Overview::TYPES.size, overview.queries.count
  end

  test 'gives up on a lookup that takes too long' do
    original = QueryGroup::TIMEOUT
    QueryGroup.send(:remove_const, :TIMEOUT)
    QueryGroup.const_set(:TIMEOUT, 0.3)
    respond = ->(type, _) {
      sleep 2 if type == 'NS'
      dns_answer('d53.co', type)
    }

    started_at = Time.monotonic_now
    overview = with_dns_response(respond) { look_up('d53.co') }
    assert_operator Time.monotonic_now - started_at, :<, 1.5
    assert_equal({ timeout: %w[NS] }, failed_types(overview))
    assert_equal 300, overview.queries.find_by(type: 'NS').duration
  ensure
    QueryGroup.send(:remove_const, :TIMEOUT)
    QueryGroup.const_set(:TIMEOUT, original)
  end

  test 'uses no database connection while looking up' do
    pool = ActiveRecord::Base.connection_pool
    threads = Queue.new
    respond = ->(type, _) {
      threads << pool.active_connection?
      dns_answer('d53.co', type)
    }
    with_dns_response(respond) { look_up('d53.co') }

    assert_equal Overview::TYPES.size, threads.size
    assert_empty Array.new(threads.size) { threads.pop }.compact
  end

  test 'shows an alias once instead of for every type' do
    respond = ->(type, _) {
      cname = 'www.d53.co. 300 IN CNAME d53.co.'
      next dns_answer('www.d53.co', type, cname) unless type == 'A'

      dns_answer('www.d53.co', type, cname, 'd53.co. 300 IN A 1.2.3.4')
    }
    overview = with_dns_response(respond) { look_up('www.d53.co') }

    assert_equal 'd53.co', overview.aliased_answer.alias_target
    assert_equal %w[A], overview.answers_with_records.map(&:type)
  end

  test 'removing it removes its lookups' do
    overview = look_up('8.8.4.4')
    assert_difference('Query.count', -1) { overview.destroy! }
  end

  private

  def look_up(domain)
    Overview.look_up!(
      Query.new(
        domain: domain, server: 'Cloudflare', type: 'A', session_id: 'mine'
      )
    )
  end

  def failed_types(overview)
    overview.failures.transform_values { |answers| answers.map(&:type) }
  end
end
