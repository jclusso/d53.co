# == Schema Information
#
# Table name: queries
#
#  id             :uuid             not null, primary key
#  dnssec_failed  :boolean
#  domain         :string
#  duration       :integer
#  results        :json             not null
#  server         :string
#  server_ip      :string
#  type           :string
#  created_at     :datetime         not null
#  updated_at     :datetime         not null
#  query_group_id :uuid
#  session_id     :string
#
# Indexes
#
#  index_queries_on_query_group_id             (query_group_id) WHERE (query_group_id IS NOT NULL)
#  index_queries_on_session_id_and_created_at  (session_id,created_at DESC)
#
# Foreign Keys
#
#  fk_rails_...  (query_group_id => query_groups.id)
#
require 'test_helper'

class QueryTest < ActiveSupport::TestCase
  test 'domain setter will strip paths' do
    query = Query.new(domain: 'd53.com/path')
    assert_equal 'd53.com', query.domain
  end

  test 'domain setter will strip just a trailing slash' do
    query = Query.new(domain: 'd53.com/')
    assert_equal 'd53.com', query.domain
  end

  test 'domain setter will strip protocols' do
    query1 = Query.new(domain: 'http://d53.com')
    query2 = Query.new(domain: 'ftp://d53.com')
    assert_equal 'd53.com', query1.domain
    assert_equal 'd53.com', query2.domain
  end

  test 'domain setter will strip spaces' do
    query = Query.new(domain: 'd53 .com')
    assert_equal 'd53.com', query.domain
  end

  test 'domain setter will strip protocol, path, and spaces together' do
    query = Query.new(domain: 'http://d53.com/this path')
    assert_equal 'd53.com', query.domain
  end

  test 'domain setter will strip trailing period' do
    query = Query.new(domain: 'd53.co.')
    assert_equal 'd53.co', query.domain
  end

  test 'domain setter will strip spaces before the protocol' do
    query = Query.new(domain: "\n https://d53.co/path\t")
    assert_equal 'd53.co', query.domain
  end

  test 'domain setter will strip ports, user info, queries, and fragments' do
    {
      'google.com:443' => 'google.com',
      'google.com.:443' => 'google.com',
      'user@google.com' => 'google.com',
      'google.com?a=b' => 'google.com',
      'google.com#a' => 'google.com',
      'https://user:pass@google.com:443/a@b?c=d#e' => 'google.com',
      '8.8.4.4:53' => '8.8.4.4',
      '[2001:4860:4860::8888]:53' => '2001:4860:4860::8888',
      '[2001:4860:4860::8888]' => '2001:4860:4860::8888'
    }.each do |value, domain|
      assert_equal domain, Query.new(domain: value).domain, value
    end
  end

  test 'domain setter will strip leading periods' do
    query = Query.new(domain: '.d53.co')
    assert_equal 'd53.co', query.domain
  end

  test 'domain setter will normalize internationalized periods' do
    query = Query.new(domain: '日本。jp。')
    assert_equal '日本.jp', query.domain
  end

  test 'domain setter will combine separate accents' do
    query = Query.new(domain: "mu\u0308nchen.de")
    assert_equal 'münchen.de', query.domain

    long_query = Query.new(
      domain: (["e\u0301" * 26] * 5).join('.'), server: 'Google', type: 'A'
    )
    assert long_query.valid?
  end

  test 'server setter will only set known server' do
    query_with_known_server = Query.new(server: 'Cloudflare')
    query_with_unknown_server = Query.new(server: 'Flarecloud')

    assert_equal 'Cloudflare', query_with_known_server.server
    assert_equal '1.1.1.1', query_with_known_server.server_ip
    assert_nil query_with_unknown_server.server
    assert_nil query_with_unknown_server.server_ip
  end

  test 'server setter is case insensitive' do
    query = Query.new(server: 'cloudflare')
    assert_equal 'Cloudflare', query.server
  end

  test 'an authoritative server has no address and is not a public resolver' do
    query = Query.new(server: 'Google')
    query.server = 'authoritative'
    assert query.authoritative?
    assert_equal 'Authoritative', query.server
    assert_nil query.server_ip
    refute_includes Query::SERVERS.keys.map(&:to_s), query.server
  end

  test 'type setter will only set known type' do
    query_with_known_type = Query.new(type: 'A')
    query_with_unknown_type = Query.new(type: 'B')
    assert_equal 'A', query_with_known_type.type
    assert_nil query_with_unknown_type.type
  end

  test 'type setter is case insensitive' do
    query = Query.new(type: 'a')
    assert_equal 'A', query.type
  end

  test 'type setter ignores nil' do
    query = Query.new(type: nil)
    assert_nil query.type
  end

  test 'domain setter ignores blank values' do
    query = Query.new(domain: 'd53.co')
    query.domain = ''
    assert_equal 'd53.co', query.domain
  end

  test 'domain_name is an alias for domain' do
    query = Query.new(domain_name: 'HTTPS://D53.co/')
    assert_equal 'd53.co', query.domain
  end

  test 'requires domain, server, and type' do
    query = Query.new
    refute query.valid?
    assert_includes query.errors[:domain], "can't be blank"
    assert_match(/\Amust be one of Cloudflare, .* or Authoritative\z/, query.errors[:server].sole)
    assert_match(/\Amust be one of A, .* or URI\z/, query.errors[:type].sole)
  end

  test 'is valid with domain, server, and type' do
    query = Query.new(domain: 'd53.co', server: 'Google', type: 'A')
    assert query.valid?
  end

  test 'is valid with any name DNS allows' do
    [
      '_dmarc.google.com', 'münchen.de', 'com', 'd53.co.', '*.google.com',
      '8.8.4.4', '2001:4860:4860::8888', '::1', "#{'a' * 63}.com",
      name_of_length(253), "#{name_of_length(253)}."
    ].each do |domain|
      query = Query.new(domain: domain, server: 'Google', type: 'A')
      assert query.valid?, "#{domain}: #{query.errors.full_messages}"
    end
  end

  test 'looks up every kind of name' do
    {
      '_dmarc.google.com' => 'TXT', 'münchen.de' => 'A', 'com.' => 'NS',
      '8.8.4.4' => 'PTR', '2001:4860:4860::8888' => 'PTR'
    }.each do |domain, type|
      query = Query.new(domain: domain, server: 'Cloudflare', type: type)
      query.do_dns_lookup!
      assert_equal 'NOERROR', query.results.dig('json', 'status'), domain
      refute_empty query.results.dig('json', 'answer'), domain
    end
  end

  test 'is invalid when the domain is blank once cleaned' do
    assert_equal ["can't be blank"], domain_errors('.')
  end

  test 'is invalid with an empty label' do
    ['a..b', 'd53.co..', "\u00ad", "a.\u00ad.b"].each do |domain|
      assert_equal ["can't have an empty label"], domain_errors(domain), domain
    end
  end

  test 'is invalid with a label that is too long' do
    message = "can't have a label over 63 characters"
    assert_equal [message], domain_errors("#{'a' * 64}.com")
    # 60 characters, but 66 once encoded
    assert_equal [message], domain_errors("#{'ü' * 60}.de")
  end

  test 'is invalid with a domain that is too long' do
    message = 'is too long (maximum is 253 characters)'
    assert_equal [message], domain_errors(name_of_length(254))
    # 199 characters, but over 253 once encoded
    assert_equal [message], domain_errors((['üaüaüaüaüa' * 2] * 9).join('.') + '.co')
  end

  test 'is invalid with control characters or backslashes' do
    ["a\u0000b.com", 'a\.b.com', '＼.com'].each do |domain|
      assert_equal ['is invalid'], domain_errors(domain), domain
    end
  end

  test 'for_session scopes to the session' do
    queries(:two).update!(session_id: 'mine')
    assert_equal [queries(:two)], Query.for_session('mine').to_a
  end

  test 'for_session is empty without a session' do
    queries(:one).update!(session_id: '')
    assert_empty Query.for_session('')
    assert_empty Query.for_session(nil)
  end

  test 'owned_by? matches the session' do
    query = queries(:one)
    assert query.owned_by?('other-session')
    refute query.owned_by?('mine')
  end

  test 'owned_by? is false without a session' do
    query = Query.new(session_id: '')
    refute query.owned_by?('')
    refute query.owned_by?(nil)
  end

  test 'duration_ms is delimited' do
    assert_equal '1,234 ms', queries(:one).duration_ms
  end

  test 'duration_ms defaults to zero' do
    assert_equal '0 ms', Query.new.duration_ms
  end

  test 'redirect_params are lowercase' do
    assert_equal(
      { domain_name: 'google.com', type: 'a', server: 'cloudflare' },
      queries(:one).redirect_params
    )
  end

  test 'do_dns_lookup! stores the lookup' do
    query = Query.new(domain: 'a.testing.d53.co', server: 'Cloudflare', type: 'A')
    with_monotonic_clock(step: 0.0125) do
      assert_same query, query.do_dns_lookup!
    end
    assert_equal 'NOERROR', query.results.dig('json', 'status')
    assert_equal '0.0.0.0', query.results.dig('json', 'answer', 0, 'address')
    assert_equal 12, query.duration
    refute query.dnssec_failed
  end

  private

  def domain_errors(domain)
    query = Query.new(domain: domain, server: 'Google', type: 'A')
    query.validate
    query.errors[:domain]
  end

  def name_of_length(length)
    ("#{'a' * 49}." * 5) + ('a' * (length - 250))
  end
end
