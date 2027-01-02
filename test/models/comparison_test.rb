require 'test_helper'

class ComparisonTest < ActiveSupport::TestCase
  test 'looks up every server and saves them together' do
    comparison = look_up('d53.co', 'NS')

    assert_equal 'NS', comparison.type
    assert_equal 'mine', comparison.session_id
    assert_equal Query::SERVERS.keys.map(&:to_s), comparison.reload.answers.map(&:server)
    assert_equal Query::SERVERS.values, comparison.answers.map(&:server_ip)
    assert_equal 1, comparison.variants.size
  end

  test 'ignores ttl, order and the case of names' do
    answers = [
      ['d53.co. 300 IN MX 1 a.d53.co.', 'd53.co. 300 IN MX 2 b.d53.co.'],
      ['D53.co. 20 IN MX 2 B.d53.co.', 'd53.co. 20 IN MX 1 a.d53.co.']
    ]
    respond = ->(type, server) {
      dns_answer('d53.co', type, *answers[server == '8.8.8.8' ? 1 : 0])
    }
    comparison = with_dns_response(respond) { look_up('d53.co', 'MX') }
    assert_equal 1, comparison.variants.size
  end

  test 'text that differs only by case is a different answer' do
    respond = ->(type, server) {
      value = server == '8.8.8.8' ? 'Token' : 'token'
      dns_answer('d53.co', type, "d53.co. 300 IN TXT \"#{value}\"")
    }
    comparison = with_dns_response(respond) { look_up('d53.co', 'TXT') }
    assert_equal [8, 1], comparison.variants.map(&:size)
  end

  test 'groups servers by answer with the most common first' do
    respond = ->(type, server) {
      address = { '1.1.1.1' => '1.0.0.1', '8.8.8.8' => '1.0.0.2' }.
        fetch(server, '1.0.0.3')
      dns_answer('d53.co', type, "d53.co. 300 IN A #{address}")
    }
    comparison = with_dns_response(respond) { look_up('d53.co', 'A') }

    assert_equal [7, 1, 1], comparison.variants.map(&:size)
    assert_equal %w[Cloudflare Google], comparison.variants.drop(1).flatten.map(&:server)
    assert_equal comparison.variants.first, comparison.most_common
  end

  test 'has no most common answer when the largest groups tie' do
    respond = ->(type, server) {
      next raise(Dnsruby::ResolvTimeout) unless %w[1.1.1.1 8.8.8.8].include?(server)

      dns_answer('d53.co', type, "d53.co. 300 IN A #{server}")
    }
    comparison = with_dns_response(respond) { look_up('d53.co', 'A') }
    assert_nil comparison.most_common
  end

  test 'a missing name differs from a name without records' do
    error = Dnsruby::NXDomain.new
    error.response = Dnsruby::Message.new('d53.co', 'A')
    respond = ->(type, server) {
      server == '8.8.8.8' ? raise(error) : dns_answer('d53.co', type)
    }
    comparison = with_dns_response(respond) { look_up('d53.co', 'A') }
    assert_equal [8, 1], comparison.variants.map(&:size)
  end

  test 'a record that cannot be shown differs from no records' do
    caller_id = 'd53.co. 300 IN RP a.d53.co. b.d53.co.'
    respond = ->(type, server) {
      dns_answer('d53.co', type, *(caller_id if server == '8.8.8.8'))
    }
    comparison = with_dns_response(respond) { look_up('d53.co', 'ANY') }

    assert_equal [8, 1], comparison.variants.map(&:size)
    assert_equal(
      %w[Google],
      comparison.answers.select(&:unsupported_records?).map(&:server)
    )
  end

  test 'the same records differ when one server failed to validate them' do
    json = { status: 'NOERROR', answer: [{ type: 'A', address: '1.2.3.4', ttl: 60 }] }
    comparison = Comparison.new(domain: 'd53.co', type: 'A')
    { 'Cloudflare' => true, 'Google' => false, 'Quad9' => false }.each do |server, failed|
      comparison.queries.build(
        domain: 'd53.co', type: 'A', server: server, dnssec_failed: failed,
        results: { json: json }
      )
    end
    comparison.queries.build(
      domain: 'd53.co', type: 'A', server: 'Dyn', dnssec_failed: true,
      results: { json: { status: 'SERVFAIL' } }
    )
    comparison.save!

    assert_equal(
      [%w[Google Quad9], %w[Cloudflare]],
      comparison.reload.variants.map { |answers| answers.map(&:server) }
    )
    assert_equal %w[Dyn], comparison.failures.map(&:server)
  end

  test 'leaves servers that did not answer out of the comparison' do
    respond = ->(type, server) {
      raise Dnsruby::ResolvTimeout if server == '8.8.8.8'

      dns_answer('d53.co', type)
    }
    comparison = with_dns_response(respond) { look_up('d53.co', 'A') }
    assert_equal %w[Google], comparison.failures.map(&:server)
    assert_equal [8], comparison.variants.map(&:size)
  end

  private

  def look_up(domain, type)
    Comparison.look_up!(
      Query.new(
        domain: domain, server: 'Cloudflare', type: type, session_id: 'mine'
      )
    )
  end
end
