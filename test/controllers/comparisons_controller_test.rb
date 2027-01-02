require 'test_helper'

class ComparisonsControllerTest < ActionDispatch::IntegrationTest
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
    assert_select 'li a[href="#answer-2"]', text: /Google\s+Answer 2/
    assert_select 'li a[href="#answer-1"]', text: /Cloudflare\s+Answer 1/
    assert_select 'li a[href="#failed"]', text: /Quad9\s+TIMEOUT/
    assert_select '#answer-2 td a', text: '1.0.0.2'

    queries = Comparison.last.queries.index_by(&:server)
    assert_select '#answer-2 p a[href=?]', query_path(queries['Google']), text: 'Google'
    assert_select '#failed h3 a[href=?]', query_path(queries['Quad9']), text: 'Quad9'
  end

  test 'show highlights only servers that differ from the most common answer' do
    answer_with = ->(addresses) {
      ->(type, server) {
        address = addresses.fetch(server, '1.0.0.1')
        dns_answer('d53.co', type, "d53.co. 300 IN A #{address}")
      }
    }
    show_comparison(answer_with.call('8.8.8.8' => '1.0.0.2'))
    assert_select 'li a span.bg-neutral-200', count: 1, text: 'Answer 2'

    show_comparison(answer_with.call(Query::SERVERS.values.index_by(&:itself)))
    assert_select 'li a', text: /Answer 9/
    assert_select 'li a span.bg-neutral-200', count: 0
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

    assert_select 'select[name="query[server]"] option[selected]', text: 'Cloudflare'

    get root_url
    assert_select 'tbody tr', 1
    assert_select 'tbody a[href=?]', comparison_path(comparison), text: 'All'

    assert_difference('Query.count', -Query::SERVERS.size) do
      delete comparison_url(comparison)
    end
    assert_redirected_to root_url
  end

  test 'the form goes back to the last single server' do
    session_id = start_session
    Query.create!(
      domain: 'd53.co', type: 'MX', server: 'Quad9', session_id: session_id,
      created_at: 1.minute.ago
    )
    comparison = Comparison.create!(domain: 'd53.co', type: 'NS', session_id: session_id)

    [root_url, comparison_url(comparison)].each do |url|
      get url
      assert_select 'select[name="query[type]"] option[selected]', text: 'NS'
      assert_select 'select[name="query[server]"] option[selected]', text: 'Quad9'
    end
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
