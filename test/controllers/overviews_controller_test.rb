require 'test_helper'

class OverviewsControllerTest < ActionDispatch::IntegrationTest
  test 'create looks up every type and shows them together' do
    post overviews_url, params: {
      query: { domain: 'https://D53.co/', type: 'PTR', server: 'Cloudflare' }
    }
    assert_redirected_to overview_url(Overview.last)
    follow_redirect!

    assert_select 'span', text: 'All'
    assert_select 'li a[href^="/queries/"]', Overview::TYPES.size
    assert_select 'caption', text: /NS records for\s+d53\.co/
    assert_select 'dt', text: 'Primary server'
    assert_select 'input[name=realtime_query][value=?]',
                  'http://www.example.com/cloudflare/all/d53.co'
  end

  test 'create shows why a domain is invalid' do
    assert_no_difference('Query.count') do
      post overviews_url, params: {
        query: { domain: 'a..b', type: 'MX', server: 'Cloudflare' }
      }
    end
    assert_response :unprocessable_content
    assert_select 'form p', text: "Domain can't have an empty label"
    assert_select 'select[name="query[type]"] option[selected]', text: 'MX'
  end

  test 'show separates failed lookups from empty ones' do
    respond = ->(type, _) {
      raise Dnsruby::ResolvTimeout if %w[MX TXT].include?(type)

      dns_answer('d53.co', type, *('d53.co. 300 IN A 1.2.3.4' if type == 'A'))
    }
    show_overview(respond)

    assert_select 'td a', text: '1.2.3.4'
    assert_select 'h3', text: 'No answer for MX and TXT'
    assert_select 'li a', text: /MX\s+TIMEOUT/
    assert_select 'li a', text: /NS\s+None/
  end

  test 'show explains a domain that does not exist once' do
    show_overview(-> { raise nxdomain })
    assert_select 'p', text: "This name doesn't exist", count: 1
  end

  test 'show says when a name has none of the records' do
    show_overview(->(type, _) { dns_answer('d53.co', type) })
    assert_select 'p', text: 'd53.co has none of these records.'
  end

  test 'show does not call an alias without other records empty' do
    cname = 'd53.co. 300 IN CNAME cdn.d53.co.'
    show_overview(->(type, _) { dns_answer('d53.co', type, cname) })
    assert_select 'ol li a', text: 'cdn.d53.co'
    assert_select 'p', text: 'cdn.d53.co has no other records of these types.'
  end

  test 'the form is accepted without JavaScript' do
    ActionController::Base.allow_forgery_protection = true
    get root_url
    token = css_select('form input[name=authenticity_token]').first['value']
    with_dns_response(->(type, _) { dns_answer('d53.co', type) }) do
      post overviews_url, params: {
        authenticity_token: token, query: { domain: 'd53.co', server: 'Google' }
      }
    end
    assert_redirected_to overview_url(Overview.last)
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  test 'a lookup links back to its group and is not removed alone' do
    overview = show_overview(->(type, _) { dns_answer('d53.co', type) })
    query = overview.queries.first

    get query_url(query)
    assert_select 'a[href=?]', overview_path(overview), text: /All records for d53.co/
    assert_select 'button', text: 'Remove', count: 0

    assert_no_difference('Query.count') { delete query_url(query) }
    assert_response :not_found
  end

  test 'recent lists one row and remove takes out the whole group' do
    overview = show_overview(->(type, _) { dns_answer('d53.co', type) })
    assert_select 'button', text: 'Remove'

    get root_url
    assert_select 'tbody tr', 1
    assert_select 'tbody a[href=?]', overview_path(overview), text: 'All'
    assert_select 'select[name="query[server]"] option[selected]', text: 'Google'

    assert_difference('Query.count', -Overview::TYPES.size) do
      delete overview_url(overview)
    end
    assert_redirected_to root_url
    follow_redirect!
    assert_select 'tbody', false
  end

  test 'the form remembers the last single type and the last server' do
    session_id = start_session
    Query.create!(
      domain: 'd53.co', type: 'MX', server: 'Quad9', session_id: session_id,
      created_at: 1.minute.ago
    )
    Overview.create!(domain: 'd53.co', server: 'Google', session_id: session_id)

    get root_url
    assert_select 'select[name="query[type]"] option[selected]', text: 'MX'
    assert_select 'select[name="query[server]"] option[selected]', text: 'Google'
  end

  test 'destroy 404s for another session' do
    overview = Overview.create!(domain: 'd53.co', server: 'Google', session_id: 'x')
    start_session

    get overview_url(overview)
    assert_select 'button', text: 'Remove', count: 0
    assert_no_difference('Overview.count') { delete overview_url(overview) }
    assert_response :not_found
  end

  private

  def show_overview(respond)
    with_dns_response(respond) { get '/google/all/d53.co' }
    follow_redirect!
    assert_response :success
    Overview.last
  end

  def nxdomain
    Dnsruby::NXDomain.new.tap do |error|
      error.response = Dnsruby::Message.new('d53.co', 'A')
    end
  end
end
