require 'test_helper'

class QueriesFlowTest < ActionDispatch::IntegrationTest
  test 'searching shows the results and adds them to recent' do
    start_session
    get root_path
    assert_select 'form[action=?]', queries_path

    post queries_path, params: {
      query: { domain: 'MX.testing.d53.co', server: 'Quad9', type: 'mx' }
    }
    follow_redirect!
    assert_select 'h2', text: 'Results'
    assert_select 'td a', text: 'mxv.testing.d53.co'

    get root_path
    assert_select 'tbody a', text: 'mx.testing.d53.co'
  end

  test 'removing a query takes it out of recent' do
    start_session
    post queries_path, params: {
      query: { domain: 'a.testing.d53.co', server: 'Cloudflare', type: 'A' }
    }
    follow_redirect!
    assert_select 'button', text: 'Remove'

    delete path
    follow_redirect!
    assert_select 'tbody a', text: 'a.testing.d53.co', count: 0
  end

  test 'a realtime lookup redirects to the results' do
    get '/google/txt/txt.testing.d53.co'
    follow_redirect!
    assert_select 'td', text: /test-text/
  end

  test 'a txt value outside ascii shows in every view' do
    response = Dnsruby::Message.new('d53.co', 'TXT')
    record = Dnsruby::RR.create('d53.co. 300 IN TXT "x"')
    record.strings = ["caf\xC3\xA9\xFF".b]
    response.add_answer(record)
    with_dns_response(-> { response }) { get '/txt/d53.co' }

    follow_redirect!
    assert_select 'td', text: /café\uFFFD/
    get path, params: { view: 'json' }
    assert_select 'code.language-json', text: /café\uFFFD/
    get path, params: { view: 'zone' }
    assert_select 'code.language-dns', text: /café\uFFFD/
  end

  test 'a shortcut works for a type named like a protocol' do
    get '/https/cloudflare.com'
    follow_redirect!
    assert_select 'dt', text: 'Protocols'
    assert_select 'dd', text: 'h3, h2'
  end
end
