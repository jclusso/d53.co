require 'test_helper'

class ComparisonsControllerTest < ActionDispatch::IntegrationTest
  test 'create compares every server' do
    post comparisons_url, params: {
      query: { domain: 'D53.co', type: 'NS', server: 'Google' }
    }
    assert_redirected_to comparison_url(Comparison.last)
    follow_redirect!

    assert_select 'p', text: 'All 9 servers agree'
    assert_select 'li a[href^="/queries/"]', Query::SERVERS.size
    assert_select 'td a', text: 'ns1.opticgrid.com', count: 1
    assert_select 'th', text: 'TTL', count: 0
    assert_select 'input[name=realtime_query][value=?]',
                  'http://www.example.com/compare/ns/d53.co'
  end

  test 'create shows why a domain is invalid' do
    assert_no_difference('Query.count') do
      post comparisons_url, params: {
        query: { domain: 'a..b', type: 'MX', server: 'Google' }
      }
    end
    assert_response :unprocessable_content
    assert_select 'form p', text: "Domain can't have an empty label"
  end

  test 'show says which servers differ and which did not answer' do
    respond = ->(type, server) {
      raise Dnsruby::ResolvTimeout if server == '9.9.9.9'

      address = server == '8.8.8.8' ? '1.0.0.2' : '1.0.0.1'
      dns_answer(
        'www.d53.co', type, 'www.d53.co. 300 IN CNAME d53.co.',
        "d53.co. 300 IN A #{address}"
      )
    }
    show_comparison(respond)

    assert_select 'p', text: 'These servers gave 2 different answers'
    assert_select 'p', text: /This can be normal/
    assert_select 'li a', text: /Google\s+Answer 2/
    assert_select 'li a', text: /Cloudflare\s+Answer 1/
    assert_select 'li a', text: /Quad9\s+TIMEOUT/
    assert_select 'h3', text: 'No answer from Quad9'
    assert_select 'td a', text: '1.0.0.2', count: 1
  end

  test 'show counts only the servers that answered' do
    show_comparison(
      ->(type, server) {
        raise Dnsruby::ResolvTimeout if server == '9.9.9.9'

        dns_answer('d53.co', type)
      }
    )
    assert_select 'p', text: 'All 8 servers that answered agree'
    assert_select 'p', text: 'No A records'
  end

  test 'show says when no server answered' do
    show_comparison(-> { raise Dnsruby::ResolvTimeout })
    assert_select 'p', text: 'No server answered'
  end

  test 'a lookup links back to its comparison' do
    comparison = show_comparison(->(type, _) { dns_answer('d53.co', type) })
    get query_url(comparison.queries.first)
    assert_select 'a[href=?]', comparison_path(comparison)
    assert_select 'button', text: 'Remove', count: 0
  end

  test 'recent lists one row and remove takes out the whole group' do
    comparison = show_comparison(->(type, _) { dns_answer('d53.co', type) })

    get root_url
    assert_select 'tbody tr', 1
    assert_select 'tbody a[href=?]', comparison_path(comparison), text: 'All'

    assert_difference('Query.count', -Query::SERVERS.size) do
      delete comparison_url(comparison)
    end
    assert_redirected_to root_url
  end

  test 'destroy 404s for another session' do
    comparison = Comparison.create!(domain: 'd53.co', type: 'A', session_id: 'x')
    start_session

    assert_no_difference('Comparison.count') do
      delete comparison_url(comparison)
    end
    assert_response :not_found
  end

  private

  def show_comparison(respond)
    with_dns_response(respond) { get '/compare/a/d53.co' }
    follow_redirect!
    assert_response :success
    Comparison.last
  end
end
