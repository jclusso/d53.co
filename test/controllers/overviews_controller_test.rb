require 'test_helper'

class OverviewsControllerTest < ActionDispatch::IntegrationTest
  test 'show links each type to its section and each section to its lookup' do
    respond = ->(type, _) {
      raise Dnsruby::ResolvTimeout if type == 'TXT'

      dns_answer('d53.co', type, *('d53.co. 300 IN A 1.2.3.4' if type == 'A'))
    }
    overview = show_overview(respond)

    assert_select 'li a[href="#a"]', text: /A\s+1 record/
    assert_select 'section#a caption', text: /A records for\s+d53\.co/
    assert_select 'section#a a[href=?]',
                  query_path(overview.queries.find_by(type: 'A'), view: 'json'),
                  text: 'JSON / Zone'
    assert_select 'li a[href="#failed-timeout"]', text: /TXT\s+TIMEOUT/
    assert_select '#failed-timeout h3 a[href=?]',
                  query_path(overview.queries.find_by(type: 'TXT')), text: 'TXT'
    assert_select 'li', text: /NS\s+None/
    assert_select 'li a', 2
  end

  test 'show leads an alias to its chain' do
    cname = 'd53.co. 300 IN CNAME cdn.d53.co.'
    show_overview(->(type, _) { dns_answer('d53.co', type, cname) })
    assert_select 'li a[href="#cname"]', text: /CNAME/
    assert_select '#cname ol li a', text: 'cdn.d53.co'
    assert_select 'p', text: 'cdn.d53.co has no other records of these types.'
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
  end

  test 'show explains a domain that does not exist once' do
    show_overview(-> { raise nxdomain })
    assert_select 'p', text: "This name doesn't exist", count: 1
  end

  test 'show says when a name has none of the records' do
    show_overview(->(type, _) { dns_answer('d53.co', type) })
    assert_select 'p', text: 'd53.co has none of these records.'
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
    assert_select 'select[name="query[type]"] option[selected]', text: 'All records'
    assert_select 'select[name="query[server]"] option[selected]', text: 'Google'

    assert_difference('Query.count', -Overview::TYPES.size) do
      delete overview_url(overview)
    end
    assert_redirected_to root_url
    follow_redirect!
    assert_select 'tbody', false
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
