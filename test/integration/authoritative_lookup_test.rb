require 'test_helper'

class AuthoritativeLookupTest < ActionDispatch::IntegrationTest
  test 'searching shows the trace and the records' do
    get root_path
    assert_select 'select[name="query[server]"] option', text: 'Authoritative'

    search 'a.testing.d53.co'
    assert_select 'h2', text: 'Trace'
    assert_equal %w[Root co d53.co], css_select('h3').map { |h3| h3.text.strip }.first(3)
    assert_select 'li p', text: /pointed to the nameservers for d53\.co\./
    assert_select 'li p', text: /gave the answer\./
    assert_select 'li p', text: /All its nameservers hold the same version/
    assert_select 'td', text: /0\.0\.0\.0/
    assert_select 'input[value$="/authoritative/a/a.testing.d53.co"]'

    get path, params: { view: 'json' }
    assert_select 'code.language-json', text: /"trace"/
    get path, params: { view: 'zone' }
    assert_select 'code.language-dns', text: /a\.testing\.d53\.co/
  end

  test 'a nameserver on a private address is explained and not asked' do
    with_dns_servers(ROOT => ->(*) { dns_referral('example.com', 'ns.example.com' => '10.0.0.1') }) do |dns|
      search 'example.com'
      assert_equal [ROOT], dns.addresses
    end
    assert_select 'li p', text: /ns\.example\.com \(10\.0\.0\.1\)\s+isn't a public address/
    assert_select 'p', text: 'The trace stopped at example.com'
  end

  test 'every way a trace can stop has an explanation' do
    %i[no_answer out_of_time alias_loop too_many_aliases too_many_steps].each do |reason|
      query = Query.create!(
        domain: 'example.com', type: 'A', server: 'Authoritative',
        results: { json: { status: 'INCOMPLETE', stopped: reason, trace: [
          { name: 'example.com', zone: '.', nameservers: ['a.root-servers.net'] }
        ] } }
      )
      get query_url(query)
      assert_select 'p', text: I18n.t("queries.states.#{reason}.title", zone: 'the root')
      assert_select 'p', text: /translation missing/i, count: 0
    end
  end

  test 'names from a nameserver are escaped' do
    query = Query.create!(
      domain: 'example.com', type: 'A', server: 'Authoritative',
      results: { json: { status: 'NOERROR', trace: [
        {
          name: 'example.com', zone: 'example.com', nameservers: ['<b>x</b>'],
          server: '<b>x</b>', address: '9.0.0.1', result: 'alias', target: '<i>y</i>',
          failures: [{ server: '<b>x</b>', problem: 'timeout' }],
          versions: [{ server: '<b>x</b>', serial: 1 }, { server: 'b', problem: 'refused' }]
        }
      ] } }
    )
    get query_url(query)
    assert_select 'b', false
    assert_select 'i', false
    assert_select 'p.text-amber-400', text: 'b refused to answer.'
  end

  test 'the results come before the trace' do
    search 'a.testing.d53.co'
    assert_equal %w[Results Trace], css_select('h2').map(&:text)
  end

  test 'different versions are not shown as a problem' do
    query = Query.create!(
      domain: 'example.com', type: 'A', server: 'Authoritative',
      results: { json: { status: 'NOERROR', trace: [
        {
          name: 'example.com', zone: 'example.com', nameservers: %w[a b], server: 'a',
          address: '9.0.0.1', result: 'answer',
          versions: [{ server: 'a', serial: 1 }, { server: 'b', serial: 2 }]
        }
      ] } }
    )
    get query_url(query)
    assert_select '.text-amber-400, .border-amber-400', false
    assert_select 'p', text: /hold different versions of this zone\. That's normal/
    assert_select 'details li', text: /b\s+serial 2/
  end

  test 'a trace uses up ten lookups however it is asked for' do
    [
      -> { get '/authoritative/a/a.testing.d53.co' },
      -> { get '/AUTHORITATIVE/a/a.testing.d53.co' },
      -> { get '/a/a.testing.d53.co?server=authoritative' },
      -> { get '/authoritative/a/a.testing.d53.co?query[server]=Google&server=Google' },
      -> { get '/authoritative/a/a.testing.d53.co?format=json' },
      -> { search 'a.testing.d53.co', follow: false },
      -> { search 'a.testing.d53.co', server: 'aUTHORITATIVE', follow: false }
    ].each_with_index do |request, index|
      LimitsLookups::STORE.clear
      use_lookups(90)
      assert_difference('Query.count', 1, index) { request.call }
      assert_equal 'Authoritative', Query.order(:created_at).last.server

      get '/a/a.testing.d53.co'
      assert_response :too_many_requests, index
    end
  end

  test 'a trace is refused when fewer than ten lookups are left' do
    use_lookups(91)
    assert_no_difference('Query.count') { search 'a.testing.d53.co', follow: false }
    assert_response :too_many_requests
    assert_select 'p', text: /authoritative lookup counts as 10/
  end

  test 'all records are refused without running a lookup' do
    message = /\AChoose one record type\. All records can't be looked up on authoritative/
    use_lookups(97)
    with_dns_servers({}) do |dns|
      assert_no_difference(%w[Query.count QueryGroup.count]) do
        search 'd53.co', server: 'authoritative', type: 'ALL', follow: false
        assert_response :unprocessable_content
        assert_select 'form p', text: message

        get '/Authoritative/all/d53.co'
        assert_response :not_found

        get '/authoritative/ALL/d53.co?format=json'
        assert_response :unprocessable_content
        assert_match message, response.parsed_body['error']
      end
      assert_empty dns.asked
    end
  end

  test 'related links avoid all records from authoritative servers' do
    search 'a.testing.d53.co'
    assert_select 'a[href=?]', '/all/a.testing.d53.co', text: /See all records/
    assert_select 'a[href=?]', '/compare/a/a.testing.d53.co', text: 'Compare on all servers'

    with_dns_response(->(type, _) { dns_answer('a.testing.d53.co', type) }) do
      get '/compare/a/a.testing.d53.co'
    end
    assert_redirected_to comparison_path(Comparison.last)
    assert_equal Query::SERVERS.keys.map(&:to_s).sort, Comparison.last.queries.map(&:server).sort
    follow_redirect!
    assert_response :success

    with_dns_response(->(type, _) { dns_answer('a.testing.d53.co', type) }) do
      get '/all/a.testing.d53.co'
    end
    assert_equal 'Cloudflare', Overview.last.server
  end

  test 'a second trace is turned away and not stored' do
    DNSTrace::RUNNING.synchronize do
      assert_no_difference('Query.count') do
        search 'a.testing.d53.co', follow: false
        assert_busy 'text/html'
        assert_select 'p', text: /run one at a time/
        assert_select 'a[href="/authoritative/a/a.testing.d53.co"]', text: 'Try again'

        get '/authoritative/a/a.testing.d53.co'
        assert_busy 'text/html'

        get '/authoritative/a/a.testing.d53.co?format=json'
        assert_busy 'application/json'
        assert_match(/one at a time/, response.parsed_body['error'])
        assert_equal '*', response.headers['Access-Control-Allow-Origin']

        get '/authoritative/a/a.testing.d53.co?format=text'
        assert_busy 'text/plain'
        assert_match(/\AError: Authoritative lookups run one at a time/, body)
      end

      get '/a/a.testing.d53.co'
      assert_response :redirect
    end

    search 'a.testing.d53.co'
  end

  test 'json has the trace' do
    get '/authoritative/a/a.testing.d53.co?format=json'
    json = response.parsed_body
    assert_equal 'NOERROR', json['status']
    assert_nil json['stopped']
    assert_equal json['trace'].last['address'], json['from']
    assert_equal 3, json['trace'].size

    get '/api'
    example = css_select('pre').map(&:text).find { |text| text.include?('"zone"') }
    assert_equal JSON.parse(example).keys, json['trace'].first.keys
    assert_select 'dd', text: /Cloudflare.*Authoritative/
    json['trace'].each { |step| assert_kind_of Array, step['failures'] }
  end

  test 'an incomplete trace is explained to api clients' do
    with_dns_servers(ROOT => ->(*) { dns_referral('example.com', 'ns.example.com' => '10.0.0.1') }) do
      get '/authoritative/a/example.com?format=json'
      assert_response :success
      json = response.parsed_body
      assert_equal %w[INCOMPLETE no_answer], json.values_at('status', 'stopped')
      assert_empty json['answer']
      assert_nil json['from']
      assert_equal(
        [{ 'server' => 'ns.example.com', 'address' => '10.0.0.1', 'problem' => 'not_public' }],
        json['trace'].last['failures']
      )

      get '/authoritative/a/example.com?format=text'
    end
    assert_match(/\A; INCOMPLETE: None of the nameservers tried for example\.com/, body)
    assert_includes body, ";   ns.example.com (10.0.0.1) isn't a public address, so it wasn't asked.\n"
    assert(body.lines.all? { |line| line.start_with?(';') && line.exclude?("\t") })
  end

  test 'text has the records, then the trace' do
    get '/authoritative/a/a.testing.d53.co?format=text'
    assert_match(/\Aa\.testing\.d53\.co\t\d+\tA\t0\.0\.0\.0\n; Trace: the root/, body)
    assert_match(/^;   .* gave the answer\.$/, body)
    assert_match(/^;   All its nameservers hold the same version/, body)
  end

  private

  def assert_busy(media_type)
    assert_response :service_unavailable
    assert_equal media_type, response.media_type
    assert_equal '7', response.headers['Retry-After']
    assert_equal 'no-store', response.headers['Cache-Control']
  end

  # A blank domain counts towards the limit without running a lookup.
  def use_lookups(count)
    count.times { post queries_path, params: { query: { domain: '' } } }
  end

  def search(domain, server: 'Authoritative', type: 'A', follow: true)
    post queries_path, params: {
      query: { domain: domain, server: server, type: type }
    }
    return unless follow

    follow_redirect!
    assert_response :success
  end
end
