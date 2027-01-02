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
    assert_select 'p', text: 'Not every nameserver answered'
  end

  private

  def search(domain)
    post queries_path, params: {
      query: { domain: domain, server: 'Authoritative', type: 'A' }
    }
    follow_redirect!
    assert_response :success
  end
end
