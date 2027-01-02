require 'test_helper'

class LookupLimitTest < ActionDispatch::IntegrationTest
  test 'the form and shortcuts share one limit' do
    use_up_limit(from: '203.0.113.1', leaving: 2)

    get '/a/a.testing.d53.co', headers: via_cloudflare('203.0.113.1')
    assert_response :redirect
    search(from: '203.0.113.1')
    assert_response :redirect

    assert_no_difference('Query.count') do
      search(from: '203.0.113.1')
      assert_response :too_many_requests

      get '/a/a.testing.d53.co', headers: via_cloudflare('203.0.113.1')
      assert_response :too_many_requests
    end
  end

  test 'looking up all records uses one for each type' do
    use_up_limit(from: '203.0.113.1', leaving: Overview::TYPES.size + 1)

    get '/all/8.8.4.4', headers: via_cloudflare('203.0.113.1')
    assert_response :redirect
    search(from: '203.0.113.1')
    assert_response :redirect
    search(from: '203.0.113.1')
    assert_response :too_many_requests
  end

  test 'looking up all records is refused when too few are left' do
    use_up_limit(from: '203.0.113.1', leaving: Overview::TYPES.size - 1)

    assert_no_difference('Query.count') do
      search(from: '203.0.113.1', domain: '8.8.4.4', type: 'All')
      assert_response :too_many_requests
    end
  end

  test 'comparing uses one for each server' do
    use_up_limit(from: '203.0.113.1', leaving: Query::SERVERS.size + 1)

    with_dns_response(->(type, _) { dns_answer('d53.co', type) }) do
      get '/compare/a/d53.co', headers: via_cloudflare('203.0.113.1')
    end
    assert_response :redirect
    search(from: '203.0.113.1')
    assert_response :redirect
    search(from: '203.0.113.1')
    assert_response :too_many_requests
  end

  test 'asking for every type on every server runs nothing and uses one' do
    use_up_limit(from: '203.0.113.1', leaving: 2)

    search(from: '203.0.113.1', type: 'All', server: 'All')
    assert_response :unprocessable_content
    search(from: '203.0.113.1')
    assert_response :redirect
  end

  test 'each visitor has their own limit' do
    use_up_limit(from: '203.0.113.1')

    search(from: '203.0.113.2')
    assert_response :redirect
  end

  test 'the limit resets after a minute' do
    use_up_limit(from: '203.0.113.1')

    travel 61.seconds do
      search(from: '203.0.113.1')
      assert_response :redirect
    end
  end

  test 'a limited visitor is told when to try again' do
    use_up_limit(from: '203.0.113.1')

    get '/a/a.testing.d53.co.json', headers: via_cloudflare('203.0.113.1')
    assert_response :too_many_requests
    assert_equal '60', response.headers['Retry-After']
    assert_equal 'text/html', response.media_type
    assert_select 'p', text: /100 lookups a minute/
  end

  test 'pages that run no lookup are not limited' do
    use_up_limit(from: '203.0.113.1')

    get root_path, headers: via_cloudflare('203.0.113.1')
    assert_response :success
  end

  private

  def via_cloudflare(ip)
    { 'Fly-Client-IP' => '172.68.1.1', 'CF-Connecting-IP' => ip }
  end

  def search(from:, domain: 'a.testing.d53.co', type: 'A', server: 'Cloudflare')
    post queries_path, headers: via_cloudflare(from), params: {
      query: { domain: domain, server: server, type: type }
    }
  end

  # A blank domain counts towards the limit without running a lookup.
  def use_up_limit(from:, leaving: 0)
    (LimitsLookups::LIMIT - leaving).times { search(from: from, domain: '') }
    assert_response :unprocessable_content
  end
end
