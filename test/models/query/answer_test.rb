require 'test_helper'

class Query::AnswerTest < ActiveSupport::TestCase
  ALIAS = { 'type' => 'CNAME', 'name' => 'cdn.d53.co', 'ttl' => 60 }.freeze
  ADDRESS = { 'type' => 'A', 'address' => '1.2.3.4', 'ttl' => 60 }.freeze

  test 'state is nil when there are records to show' do
    assert_nil answer('NOERROR', [ADDRESS]).state
    assert_nil answer('NOERROR', [ALIAS, ADDRESS]).state
    assert_nil answer('NOERROR', [ALIAS], type: 'CNAME').state
  end

  test 'state explains what went wrong' do
    {
      'NXDOMAIN' => :nxdomain, 'SERVFAIL' => :servfail, 'TIMEOUT' => :timeout,
      'NOTIMP' => :notimp, 'NOT IMPLEMENTED' => :notimp, 'REFUSED' => :refused,
      'OTHER ERROR' => :error
    }.each { |status, state| assert_equal state, answer(status).state }
  end

  test 'state tells an empty answer from an alias that leads nowhere' do
    assert_equal :no_records, answer('NOERROR').state
    assert_equal :alias_without_records, answer('NOERROR', [ALIAS]).state
    assert_equal :broken_alias, answer('NXDOMAIN', [ALIAS]).state
    assert_equal :unsupported_records, answer('NOERROR', []).state
  end

  test 'every state has a title and a body' do
    %i[
      no_records unknown alias_without_records unsupported_records nxdomain
      broken_alias servfail timeout notimp refused error
    ].each do |state|
      assert I18n.exists?("queries.states.#{state}.title")
      assert I18n.exists?("queries.states.#{state}.body")
    end
  end

  test 'the notimp status is the same for older queries' do
    assert_equal 'NOTIMP', answer('NOT IMPLEMENTED').status
  end

  test 'owners follow the alias chain when they were not stored' do
    records = answer('NOERROR', [ALIAS, ADDRESS]).records
    assert_equal %w[d53.co cdn.d53.co], records.map(&:owner)
  end

  test 'owners are used when stored' do
    record = ADDRESS.merge('owner' => 'other.d53.co')
    assert_equal 'other.d53.co', answer('NOERROR', [record]).records.first.owner
  end

  test 'aliases are in the order they lead, however they were sent' do
    links = [%w[b c], %w[a B], %w[c d]].map do |owner, target|
      ALIAS.merge('owner' => owner, 'name' => target)
    end
    answer = answer('NXDOMAIN', links, domain: 'a')
    assert_equal %w[a b c], answer.aliases.map(&:owner)
    assert_equal 'd', answer.alias_target
  end

  test 'aliases that point at each other are listed once' do
    links = [%w[a b], %w[b a]].map do |owner, target|
      ALIAS.merge('owner' => owner, 'name' => target)
    end
    assert_equal %w[a b], answer('NOERROR', links).aliases.map(&:owner)
  end

  test 'groups split an answer by type and leave out the aliases' do
    assert_equal %w[A], answer('NOERROR', [ALIAS, ADDRESS]).groups.keys
  end

  test 'an any lookup shows a cname as a record of its own' do
    answer = answer('NOERROR', [ALIAS], type: 'ANY')
    assert_equal %w[CNAME], answer.groups.keys
    assert_nil answer.state
  end

  test 'reads results stored as a status and answer' do
    answer = Query.new(
      domain: 'd53.co', type: 'A',
      results: { 'status' => 'NOERROR', 'answer' => [ADDRESS] }
    ).answer
    assert_equal 'NOERROR', answer.status
    assert_equal 1, answer.records.size
    assert_nil answer.zone
  end

  test 'reads results stored as a list of records' do
    record = { 'exchange' => 'mx.d53.co', 'preference' => 1, 'ttl' => 60 }
    answer = Query.new(domain: 'd53.co', type: 'MX', results: [record]).answer
    assert_nil answer.status
    assert_equal 'MX', answer.records.first.type
    assert_nil answer.state

    answer = Query.new(domain: 'd53.co', type: 'MX', results: []).answer
    assert_equal :unknown, answer.state
  end

  test 'reads blank results' do
    assert_equal :unknown, Query.new(domain: 'd53.co', results: {}).answer.state
  end

  test 'dnssec_failed? needs an answer once validation is off' do
    assert answer('NOERROR', [ADDRESS], dnssec_failed: true).dnssec_failed?
    refute answer('SERVFAIL', dnssec_failed: true).dnssec_failed?
    refute answer('NOERROR', [ADDRESS]).dnssec_failed?
  end

  test 'needs_service_name? is for srv and tlsa lookups on a plain domain' do
    assert answer('NOERROR', type: 'SRV').needs_service_name?
    assert answer('NXDOMAIN', type: 'TLSA').needs_service_name?
    refute answer('TIMEOUT', type: 'SRV').needs_service_name?
    refute answer('NOERROR', type: 'A').needs_service_name?
    refute answer('NOERROR', type: 'SRV', domain: '_sip._tcp.d53.co').
      needs_service_name?
  end

  test 'as_json always has the same keys' do
    answer = answer('NXDOMAIN')
    assert_equal(
      %w[domain type server from duration status dnssec_failed answer],
      answer.as_json.keys
    )
    assert_equal [], answer.as_json['answer']
    assert_equal [ADDRESS], answer('NOERROR', [ADDRESS]).as_json['answer']
  end

  test 'text_lines start with the aliases' do
    lines = answer('NOERROR', [ADDRESS, ALIAS]).text_lines
    assert_equal %w[CNAME A], lines.map { |line| line.split("\t")[2] }
  end

  private

  def answer(status, records = nil, **attributes)
    json = { 'status' => status, 'answer' => records }.compact
    Query.new(
      domain: 'd53.co', type: 'A', results: { 'json' => json }, **attributes
    ).answer
  end
end
