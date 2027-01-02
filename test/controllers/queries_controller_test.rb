require 'test_helper'

class QueriesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @query = queries(:one)
  end

  test 'should get index' do
    get queries_url
    assert_response :success
  end

  test 'index only lists queries from the current session' do
    session_id = start_session
    queries(:two).update!(session_id: session_id)

    get queries_url
    assert_select 'tbody tr', 1
    assert_select 'tbody a', text: queries(:two).domain
  end

  test 'index lists nothing without a session' do
    get queries_url
    assert_select 'tbody', false
  end

  test 'index ignores a filter for every query' do
    get queries_url(filter: 'all')
    assert_select 'tbody', false

    queries(:two).update!(session_id: start_session)
    get queries_url(filter: 'all')
    assert_select 'tbody tr', 1
    assert_select 'tbody a', text: queries(:two).domain
  end

  test 'index clamps the limit' do
    session_id = start_session
    Query.insert_all(
      Array.new(30) do |i|
        {
          domain: "#{i}.d53.co", type: 'A', server: 'Cloudflare',
          server_ip: '1.1.1.1', results: {}, session_id: session_id
        }
      end
    )

    get queries_url
    assert_select 'tbody tr', 25

    get queries_url(limit: 27)
    assert_select 'tbody tr', 27

    get queries_url(limit: 1000)
    assert_select 'tbody tr', 30
  end

  test 'index prefills type and server from the latest query' do
    session_id = start_session
    queries(:two).update!(session_id: session_id)

    get queries_url
    assert_select 'select[name="query[type]"] option[selected]', text: 'NS'
    assert_select 'select[name="query[server]"] option[selected]', text: 'Google'
  end

  test 'should create query' do
    domain = 'create.testing.d53.co'
    assert_difference('Query.count') do
      post queries_url, params: {
        query: { domain: domain, server: 'Cloudflare', type: 'A' }
      }
    end

    assert_redirected_to query_url(Query.find_by(domain: domain))
  end

  test 'create stores the lookup results and session' do
    session_id = start_session
    with_monotonic_clock(step: 0.0125) do
      post queries_url, params: {
        query: { domain: 'a.testing.d53.co', server: 'Google', type: 'A' }
      }
    end

    query = Query.order(:created_at).last
    assert_equal session_id, query.session_id
    assert_equal '8.8.8.8', query.server_ip
    assert_equal 'NOERROR', query.results.dig('json', 'status')
    assert_equal 12, query.duration
  end

  test 'the form starts with a and cloudflare' do
    get root_url
    assert_select 'select[name="query[type]"] option[selected]', text: 'A'
    assert_select 'select[name="query[server]"] option[selected]', text: 'Cloudflare'
    assert_select 'select[name="query[type]"] option:first-child', text: 'All records'
  end

  test 'create looks up every type' do
    assert_difference('Query.count', Overview::TYPES.size) do
      post queries_url, params: {
        query: { domain: 'https://D53.co/', type: 'All', server: 'Cloudflare' }
      }
    end
    assert_redirected_to overview_url(Overview.last)
    follow_redirect!

    assert_select 'span', text: 'All'
    assert_select 'h3', text: /NS records for\s+d53\.co/
    assert_select 'dt', text: 'Primary server'
    assert_select 'select[name="query[type]"] option[selected]', text: 'All records'
    assert_select 'input[name=realtime_query][value=?]',
                  'http://www.example.com/cloudflare/all/d53.co'
  end

  test 'create keeps the choice of every type when the domain is invalid' do
    assert_no_difference('Query.count') do
      post queries_url, params: {
        query: { domain: 'a..b', type: 'All', server: 'Google' }
      }
    end
    assert_response :unprocessable_content
    assert_select 'form p', text: "Domain can't have an empty label"
    assert_select 'select[name="query[type]"] option[selected]', text: 'All records'
    assert_select 'select[name="query[server]"] option[selected]', text: 'Google'
  end

  test 'create compares every server' do
    assert_difference('Query.count', Query::SERVERS.size) do
      post queries_url, params: {
        query: { domain: 'D53.co', type: 'NS', server: 'All' }
      }
    end
    assert_redirected_to comparison_url(Comparison.last)
    follow_redirect!

    assert_select 'p', text: 'All 9 servers agree'
    assert_select 'li a[href="#answer-1"]', Query::SERVERS.size
    assert_select 'td a', text: 'ns1.opticgrid.com', count: 1
    assert_select 'th', text: 'TTL', count: 0
    assert_select 'input[name=realtime_query][value=?]',
                  'http://www.example.com/compare/ns/d53.co'
  end

  test 'create asks for one type or one server instead of everything' do
    assert_no_difference('Query.count') do
      post queries_url, params: {
        query: { domain: 'd53.co', type: 'All', server: 'All' }
      }
    end
    assert_response :unprocessable_content
    assert_select 'form p', text: /\AChoose one record type or one server/
    assert_select 'option[selected]', text: 'All records'
    assert_select 'option[selected]', text: 'All servers'
  end

  test 'create renders index when invalid' do
    assert_no_difference('Query.count') do
      post queries_url, params: {
        query: { domain: '', server: 'Cloudflare', type: 'A' }
      }
    end

    assert_response :unprocessable_content
    assert_select 'form[action=?]', queries_path
    assert_select 'form p', text: "Domain can't be blank"
  end

  test 'create shows why a domain is invalid' do
    {
      '.' => "Domain can't be blank",
      'a..b' => "Domain can't have an empty label",
      "#{'a' * 70}.com" => "Domain can't have a label over 63 characters"
    }.each do |domain, message|
      assert_no_difference('Query.count') do
        post queries_url, params: {
          query: { domain: domain, server: 'Cloudflare', type: 'A' }
        }
      end

      assert_response :unprocessable_content
      assert_select 'form p', text: message
    end
  end

  test 'create stores the session on the first visit' do
    post queries_url, params: {
      query: { domain: 'a.testing.d53.co', server: 'Cloudflare', type: 'A' }
    }
    follow_redirect!
    assert_select 'button', text: 'Remove'
  end

  test 'should show query' do
    get query_url(@query)
    assert_response :success
    assert_select 'span', text: @query.domain
    assert_select 'span', text: '1,234 ms'
  end

  test 'show links to all records without letting crawlers follow' do
    get query_url(@query)
    assert_select 'a[rel=nofollow][href=?]', '/cloudflare/all/google.com',
                  text: 'See all records for google.com'
    assert_select 'a[rel=nofollow][href=?]', '/compare/a/google.com',
                  text: 'Compare on all servers'

    @query.update!(domain: '8.8.4.4', type: 'PTR')
    get query_url(@query)
    assert_select 'a', text: /See all records/, count: 0
  end

  test 'show 404s for an unknown query' do
    get query_url(SecureRandom.uuid)
    assert_response :not_found
  end

  test 'show defaults to the table view' do
    get query_url(@query)
    assert_select 'nav a[aria-current=page]', text: 'Table'
    assert_select 'table td a[href=?]', '/cloudflare/ptr/142.250.80.46',
                  text: '142.250.80.46'
    assert_select 'table button[value=?]', '142.250.80.46'
    assert_select 'table td', text: /5 min\s+300s/
  end

  test 'show ignores an unknown view' do
    get query_url(@query, view: 'xml')
    assert_select 'nav a[aria-current=page]', text: 'Table'
  end

  test 'show renders the json view' do
    get query_url(@query, view: 'json')
    assert_select 'code.language-json', text: /142\.250\.80\.46/
    assert_select 'nav a[aria-current=page]', text: 'JSON'
  end

  test 'show renders the zone view' do
    get query_url(@query, view: 'zone')
    assert_select 'code.language-dns', text: /google\.com\.\s+300\s+IN\s+A/
    assert_select 'nav a[aria-current=page]', text: 'Zone'
  end

  test 'show remembers the last view' do
    get query_url(@query, view: 'zone')
    get query_url(queries(:dnssec_failed))
    assert_select 'code.language-dns'

    get query_url(@query, view: 'json')
    get query_url(queries(:dnssec_failed))
    assert_select 'code.language-json'
  end

  test 'show falls back to the table without a zone' do
    get query_url(queries(:two), view: 'zone')
    assert_select 'nav a', text: 'Zone', count: 0
    assert_select 'span', text: 'TIMEOUT'
    assert_select 'p', text: /Google \(8\.8\.8\.8\) didn't answer in time/
  end

  test 'show sorts mx records by preference' do
    show_answer(
      'MX',
      [
        { type: 'MX', exchange: 'b.d53.co', preference: 20, ttl: 60 },
        { type: 'MX', exchange: 'a.d53.co', preference: 10, ttl: 60 }
      ]
    )
    assert_equal(
      %w[a.d53.co b.d53.co], css_select('tbody td a').map { |link| link.text.strip }
    )
    assert_select 'a[href="/cloudflare/a/a.d53.co"]'
  end

  test 'show escapes and joins txt values' do
    show_answer(
      'TXT', [{ type: 'TXT', strings: ['<b>one', ' two</b>'], ttl: 60 }]
    )
    assert_select 'td b', count: 0
    assert_select 'td button[value=?]', '<b>one two</b>'
    assert_select 'td', text: /2 strings joined/
  end

  test 'show explains a cname chain' do
    show_answer(
      'A',
      [
        { type: 'CNAME', name: 'cdn.d53.co', ttl: 60 },
        { type: 'A', address: '1.2.3.4', ttl: 60 }
      ]
    )
    assert_select 'ol li', 2
    assert_select 'ol li a', text: 'cdn.d53.co'
    assert_select 'caption', text: /A records for\s+cdn\.d53\.co/
  end

  test 'show labels the fields of a long record' do
    show_answer(
      'SOA',
      [
        {
          type: 'SOA', mname: 'ns1.d53.co', rname: 'dns.d53.co', serial: 1,
          refresh: 900, retry: 900, expire: 1800, minimum: 60, ttl: 30
        }
      ]
    )
    assert_select 'dt', text: 'Contact'
    assert_select 'dd', text: /dns@d53\.co/
  end

  test 'show does not link a name the lookup route rejects' do
    show_answer('PTR', [{ type: 'CNAME', name: '1.0/25.2.0.192.in-addr.arpa', ttl: 60 }])
    assert_select 'ol span', text: '1.0/25.2.0.192.in-addr.arpa'
  end

  test 'show explains an empty answer' do
    show_answer('SRV', nil)
    assert_select 'p', text: 'No SRV records'
    assert_select 'code', text: '_sip._tcp.d53.co'
  end

  test 'show renders the oldest stored results' do
    query = Query.create!(
      domain: 'd53.co', type: 'A', server: 'Cloudflare',
      results: [{ address: '1.2.3.4', ttl: 60 }]
    )
    get query_url(query)
    assert_select 'td a', text: '1.2.3.4'
    assert_select 'nav a', text: 'Zone', count: 0

    get query_url(query, view: 'json')
    assert_select 'code.language-json', text: /1\.2\.3\.4/
  end

  test 'show warns when dnssec validation failed' do
    get query_url(queries(:dnssec_failed))
    assert_select 'p', text: /failed DNSSEC validation/
  end

  test 'show does not warn when dnssec validation passed' do
    get query_url(@query)
    assert_select 'p', text: /failed DNSSEC validation/, count: 0
  end

  test 'show links to the realtime lookup' do
    get query_url(@query)
    assert_select 'input[name=realtime_query][value=?]',
                  'http://www.example.com/cloudflare/a/google.com'
  end

  test 'show only offers removal to the owner' do
    get query_url(@query)
    assert_select 'button', text: 'Remove', count: 0

    @query.update!(session_id: session.id.to_s)
    get query_url(@query)
    assert_select 'button', text: 'Remove'
  end

  test 'should destroy query' do
    @query.update!(session_id: start_session)

    assert_difference('Query.count', -1) do
      delete query_url(@query)
    end

    assert_redirected_to root_url
  end

  test 'destroy 404s for another session' do
    start_session

    assert_no_difference('Query.count') do
      delete query_url(@query)
    end

    assert_response :not_found
  end

  test 'destroy 404s without a session' do
    @query.update!(session_id: '')

    assert_no_difference('Query.count') do
      delete query_url(@query)
    end

    assert_response :not_found
  end

  private

  def show_answer(type, answer)
    query = Query.create!(
      domain: 'd53.co', type: type, server: 'Cloudflare',
      results: { json: { status: 'NOERROR', answer: answer }.compact, zone: 'zone' }
    )
    get query_url(query)
  end
end
