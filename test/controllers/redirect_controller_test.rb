require 'test_helper'

class RedirectControllerTest < ActionDispatch::IntegrationTest
  setup do
    @domain = 'redirect.testing.d53.co'
  end

  test 'should create query with server, type, and domain' do
    get "/google/mx/#{@domain}"

    assert_redirected_to query_path(new_query)
    assert_equal 'Google', new_query.server
    assert_equal 'MX', new_query.type
    assert_equal @domain, new_query.domain
  end

  test 'should create query with type and domain' do
    get "/mx/#{@domain}"

    assert_redirected_to query_path(new_query)
    assert_equal 'Cloudflare', new_query.server
    assert_equal 'MX', new_query.type
    assert_equal @domain, new_query.domain
  end

  test 'should trace an authoritative lookup' do
    get '/Authoritative/a/a.testing.d53.co'

    query = Query.find_by(domain: 'a.testing.d53.co')
    assert_redirected_to query_path(query)
    assert_equal 'Authoritative', query.server
    assert_nil query.server_ip
    assert_equal 'NOERROR', query.results.dig('json', 'status')
  end

  test 'should refuse to prefetch an authoritative lookup' do
    assert_no_difference('Query.count') do
      get '/authoritative/a/a.testing.d53.co', headers: { 'Sec-Purpose' => 'prefetch' }
    end
    assert_response :service_unavailable
  end

  test 'should look up all records with and without a server' do
    { '/all/8.8.4.4' => 'Cloudflare', '/GoOgLe/ALL/8.8.4.4' => 'Google' }.each do |path, server|
      assert_difference('Overview.count') { get path }
      overview = Overview.find_by!(server: server)
      assert_redirected_to overview_path(overview)
      assert overview.session_id.present?
    end
  end

  test 'should compare every server' do
    with_dns_response(->(type, _) { dns_answer(@domain, type) }) do
      get "/compare/Mx/#{@domain}"
    end

    comparison = Comparison.last
    assert_redirected_to comparison_path(comparison)
    assert_equal 'MX', comparison.type
    assert comparison.session_id.present?
  end

  test 'should 404 a comparison of everything or nothing' do
    assert_no_difference('Query.count') do
      %w[/compare/all/d53.co /compare/x/d53.co /compare/a/a..b /compare/d53.co].each do |path|
        get path
        assert_response :not_found, path
      end
    end
  end

  test 'should 404 unless type and domain' do
    get "/#{@domain}"
    assert_response :not_found
  end

  test 'should 404 unless valid type' do
    get "/x/#{@domain}"
    assert_response :not_found
  end

  test 'should 404 unless server' do
    get "/flarecloud/a/#{@domain}"
    assert_response :not_found
  end

  test 'should allow case insensitive type' do
    get "/A/#{@domain}"
    assert_response :redirect
  end

  test 'should allow case insensitive server' do
    get "/GoOgLe/a/#{@domain}"
    assert_response :redirect
  end

  test 'should strip a format from the domain' do
    get "/a/#{@domain}.json"

    assert_redirected_to query_path(new_query)
    assert_equal 'A', new_query.type
  end

  test 'should store the lookup results and session' do
    session_id = start_session
    get "/a/#{@domain}"

    assert_equal session_id, new_query.session_id
    assert_equal '1.1.1.1', new_query.server_ip
    assert new_query.results.dig('json', 'status').present?
  end

  test 'should 404 when the domain is blank once cleaned' do
    assert_no_difference('Query.count') do
      get '/a/%20'
    end

    assert_response :not_found
  end

  test 'should 404 when the domain is invalid' do
    assert_no_difference('Query.count') do
      ["#{'a' * 70}.com", 'a..b', '%00.com'].each do |domain|
        get "/a/#{domain}"
        assert_response :not_found, domain
        get "/all/#{domain}"
        assert_response :not_found, domain
      end
    end
  end

  test 'should strip a port from the domain' do
    get "/a/#{@domain}:443"
    assert_redirected_to query_path(new_query)
  end

  test 'should store the session on the first visit' do
    get "/a/#{@domain}"
    assert new_query.session_id.present?

    follow_redirect!
    assert_select 'button', text: 'Remove'

    get root_path
    assert_select 'tbody a', text: @domain
  end

  test 'should refuse a prefetch without running a lookup' do
    [
      { 'X-Sec-Purpose' => 'prefetch' },
      { 'Sec-Purpose' => 'prefetch' },
      { 'Sec-Purpose' => 'prefetch;prerender' },
      { 'Purpose' => 'prefetch' }
    ].each do |headers|
      assert_no_difference('Query.count') do
        get "/a/#{@domain}", headers: headers
      end

      assert_response :service_unavailable
      assert_equal 'no-store', response.headers['Cache-Control']

      assert_no_difference('Query.count') do
        get "/all/#{@domain}", headers: headers
        get "/compare/a/#{@domain}", headers: headers
      end
      assert_response :service_unavailable
    end
  end

  test 'should not prefetch shortcut links on hover' do
    get query_url(queries(:one))
    assert_select 'meta[name="turbo-prefetch"][content="false"]'
  end

  private

  def new_query
    @new_query ||= Query.find_by(domain: @domain)
  end
end
