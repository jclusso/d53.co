require 'test_helper'

class ApiTest < ActionDispatch::IntegrationTest
  CURL = { 'Accept' => '*/*', 'User-Agent' => 'curl/8.7.1' }.freeze

  setup { LimitsLookups::STORE.clear }
  teardown { LimitsLookups::STORE.clear }

  test 'curl gets one record per line' do
    get '/mx/mx.testing.d53.co', headers: CURL
    assert_response :success
    assert_equal 'text/plain', response.media_type
    assert_equal "mx.testing.d53.co\t300\tMX\t0 mxv.testing.d53.co\n", body

    get '/google/a/a.testing.d53.co', headers: CURL
    assert_equal "a.testing.d53.co\t300\tA\t0.0.0.0\n", body
  end

  test 'json has a stable shape' do
    with_monotonic_clock(step: 0.0125) do
      get '/mx/mx.testing.d53.co?format=json'
    end
    assert_response :success
    assert_equal 'application/json', response.media_type
    assert_equal(
      {
        'domain' => 'mx.testing.d53.co', 'type' => 'MX',
        'server' => 'Cloudflare', 'from' => '1.1.1.1', 'duration' => 12,
        'status' => 'NOERROR', 'dnssec_failed' => false,
        'answer' => [
          {
            'type' => 'MX', 'exchange' => 'mxv.testing.d53.co',
            'preference' => 0, 'owner' => 'mx.testing.d53.co', 'ttl' => 300
          }
        ]
      }, response.parsed_body
    )
  end

  test 'the accept header chooses json' do
    get '/a/a.testing.d53.co', headers: { 'Accept' => 'application/json' }
    assert_equal '0.0.0.0', response.parsed_body.dig('answer', 0, 'address')
  end

  test 'a name that does not exist is a successful lookup' do
    get '/a/example.invalid?format=json'
    assert_response :success
    assert_equal 'NXDOMAIN', response.parsed_body['status']
    assert_empty response.parsed_body['answer']

    get '/a/example.invalid?format=text'
    assert_response :success
    assert_match(/\A; NXDOMAIN: There are no DNS records .* example\.invalid\..*\n\z/, body)
  end

  test 'an empty answer is a successful lookup' do
    get '/a/redirect.testing.d53.co?format=json'
    assert_response :success
    assert_equal 'NOERROR', response.parsed_body['status']
    assert_empty response.parsed_body['answer']

    get '/a/redirect.testing.d53.co', headers: CURL
    assert_response :success
    assert_match(/\A; NOERROR: .*\n\z/, body)
  end

  test 'an answer that failed dnssec says so' do
    get '/a/dnssec-failed.org?format=json'
    assert response.parsed_body['dnssec_failed']

    get '/a/dnssec-failed.org', headers: CURL
    warning, record = body.lines
    assert_match(/\A; This domain failed DNSSEC validation/, warning)
    assert_match(/\tA\t96\.99\.227\.255\n\z/, record)
  end

  test 'text is not escaped for html' do
    get '/ANY/d53.co', headers: CURL
    assert_match(/\A; NOTIMP: Cloudflare doesn't answer ANY lookups/, body)
  end

  test 'invalid input is explained in the format requested' do
    {
      '/a/a..b' => "Domain can't have an empty label",
      '/a/%20' => "Domain can't be blank",
      '/x/d53.co' => 'Type must be one of A, AAAA,',
      '/flarecloud/a/d53.co' => 'Server must be one of Cloudflare, Google,'
    }.each do |path, message|
      assert_no_difference('Query.count') do
        get path, params: { format: 'json' }
        assert_response :unprocessable_content
        assert_includes response.parsed_body['error'], message

        get path, headers: CURL
        assert_response :unprocessable_content
        assert_equal 'text/plain', response.media_type
        assert_includes body, "Error: #{message}"
      end
    end
  end

  test 'a mistyped lookup honors a format at the end of the path' do
    get '/x/d53.co.json', headers: CURL
    assert_response :unprocessable_content
    assert_match(/\AType must be one of/, response.parsed_body['error'])

    get '/x/d53.co.html', headers: CURL
    assert_response :not_found
  end

  test 'the api shares the limit with the site' do
    (LimitsLookups::LIMIT - 1).times { post queries_path, params: { query: { domain: '' } } }
    get '/a/a.testing.d53.co', headers: CURL
    assert_response :success

    assert_no_difference('Query.count') do
      get '/a/a.testing.d53.co', headers: CURL
      assert_response :too_many_requests
      assert_equal 'text/plain', response.media_type
      assert_match(/\AError: You can run 100 lookups a minute/, body)
      assert_equal '60', response.headers['Retry-After']

      get '/a/a.testing.d53.co?format=json'
      assert_response :too_many_requests
      assert_match(/100 lookups a minute/, response.parsed_body['error'])
      assert_equal '60', response.headers['Retry-After']
      assert_equal '*', response.headers['Access-Control-Allow-Origin']
      assert_equal 'no-store', response.headers['Cache-Control']
    end
  end

  test 'a lookup is stored without a session or a cookie' do
    start_session
    %w[json text].each do |format|
      assert_difference('Query.count') do
        get '/a/a.testing.d53.co', params: { format: format }
      end
      assert_nil response.headers['Set-Cookie']
      assert_nil Query.order(:created_at).last.session_id
    end
  end

  test 'all records come back as single lookups in json' do
    get '/all/d53.co?format=json'
    assert_response :success
    all = response.parsed_body
    assert_equal %w[domain type server duration answers], all.keys
    assert_equal %w[d53.co All Cloudflare], all.values_at('domain', 'type', 'server')
    assert_equal Overview::TYPES, all['answers'].pluck('type')
    assert_nil Overview.last.session_id

    get '/ns/d53.co?format=json'
    assert_equal(
      response.parsed_body.except('duration'),
      all['answers'].find { |answer| answer['type'] == 'NS' }.except('duration')
    )
  end

  test 'all records are listed in text with the problems first' do
    respond = ->(type, _) {
      raise Dnsruby::ResolvTimeout if %w[MX TXT].include?(type)

      cname = 'www.d53.co. 300 IN CNAME d53.co.'
      dns_answer('www.d53.co', type, cname, *('d53.co. 60 IN A 1.2.3.4' if type == 'A'))
    }
    with_dns_response(respond) { get '/all/www.d53.co', headers: CURL }

    assert_equal 'text/plain', response.media_type
    empty, timeout, *records = body.lines(chomp: true)
    assert_equal '; No AAAA, NS, SOA, CAA, HTTPS or DS records.', empty
    assert_match(/\A; MX and TXT: TIMEOUT: Cloudflare \(1\.1\.1\.1\)/, timeout)
    assert_equal(
      ["www.d53.co\t300\tCNAME\td53.co", "d53.co\t60\tA\t1.2.3.4"], records
    )
  end

  test 'all records of a name that does not exist say so once' do
    respond = -> {
      raise Dnsruby::NXDomain.new.tap { _1.response = dns_answer('d53.co', 'A') }
    }
    with_dns_response(respond) { get '/all/d53.co', headers: CURL }
    assert_match(/\A; NXDOMAIN: There are no DNS records .*\n\z/, body)
  end

  test 'a comparison groups servers by answer' do
    respond = ->(type, server) {
      raise Dnsruby::ResolvTimeout if server == '9.9.9.9'

      address = server == '8.8.8.8' ? '1.0.0.2' : '1.0.0.1'
      dns_answer('d53.co', type, "d53.co. 60 IN A #{address}")
    }
    with_dns_response(respond) { get '/compare/a/d53.co?format=json' }

    comparison = response.parsed_body
    assert_equal %w[domain type server duration same_answers answers], comparison.keys
    assert_equal [7, 1], comparison['same_answers'].map(&:size)
    assert_equal %w[Google], comparison['same_answers'].last
    assert_equal Query::SERVERS.keys.map(&:to_s), comparison['answers'].pluck('server')
    assert_equal 60, comparison.dig('answers', 0, 'answer', 0, 'ttl')
    assert_equal 'TIMEOUT', comparison.dig('answers', 2, 'status')

    with_dns_response(respond) { get '/compare/a/d53.co', headers: CURL }
    lines = body.lines(chomp: true)
    assert_equal '; These servers gave 2 different answers.', lines.first
    assert_equal ['; Google:', "d53.co\t\tA\t1.0.0.2"], lines[3..4]
    assert_equal '; No answer from Quad9 (TIMEOUT).', lines.last
  end

  test 'a comparison that cannot run is explained' do
    {
      '/compare/all/d53.co' => 'Choose one record type or one server',
      '/compare/x/d53.co' => 'Type must be one of A,'
    }.each do |path, message|
      assert_no_difference('Query.count') { get path, headers: CURL }
      assert_response :unprocessable_content
      assert_match(/\AError: #{message}/, body)
    end
  end

  test 'no format is cached' do
    [{}, CURL, { 'Accept' => 'application/json' }].each do |headers|
      get '/a/a.testing.d53.co', headers: headers
      assert_equal 'no-store', response.headers['Cache-Control']
    end
  end

  test 'only json can be read by other sites' do
    get '/a/a.testing.d53.co?format=json', headers: { 'Origin' => 'https://example.com' }
    assert_equal '*', response.headers['Access-Control-Allow-Origin']
    assert_nil response.headers['Access-Control-Allow-Credentials']

    [CURL, {}].each do |headers|
      get '/a/a.testing.d53.co', headers: { 'Origin' => 'https://example.com', **headers }
      assert_nil response.headers['Access-Control-Allow-Origin']
    end
  end

  test 'a prefetch is refused' do
    assert_no_difference('Query.count') do
      get '/a/a.testing.d53.co?format=json', headers: { 'Sec-Purpose' => 'prefetch' }
    end
    assert_response :service_unavailable
  end

  test 'the guide is linked and its example matches a real answer' do
    get root_path
    assert_select 'footer a[href=?]', '/api', text: 'API'

    get '/api'
    assert_response :success
    assert_select 'footer a[aria-current=page]', text: 'API', count: 1
    example = css_select('pre').map(&:text).find { |text| text.start_with?("{\n") }
    get '/mx/mx.testing.d53.co?format=json'
    assert_equal keys(response.parsed_body), keys(JSON.parse(example))
  end

  private

  def keys(answer)
    [answer.keys, answer['answer'].first.keys]
  end
end
