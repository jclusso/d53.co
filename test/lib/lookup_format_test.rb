require 'test_helper'

class LookupFormatTest < ActiveSupport::TestCase
  BROWSER = 'text/html,application/xhtml+xml,application/xml;q=0.9,' \
            'image/avif,image/webp,*/*;q=0.8'.freeze

  test 'browsers get a page whatever the path ends in' do
    assert_equal :html, format_of(accept: BROWSER, agent: 'Mozilla/5.0')
    assert_equal :html, format_of('/mx/d53.co.json', accept: BROWSER, agent: 'Mozilla/5.0')
    assert_equal :html, format_of(accept: '*/*', agent: 'Mozilla/5.0')
    assert_equal :html, format_of(accept: nil, agent: nil)
  end

  test 'the format parameter wins' do
    assert_equal :json, format_of('/mx/d53.co?format=json', accept: BROWSER)
    assert_equal :text, format_of('/mx/d53.co?format=text', accept: 'application/json')
    assert_equal :html, format_of('/mx/d53.co?format=html', agent: 'curl/8.7.1')
  end

  test 'an unknown format parameter is ignored' do
    assert_equal :html, format_of('/mx/d53.co?format=xml', accept: BROWSER)
    assert_equal :html, format_of('/mx/d53.co?format[a]=json', accept: BROWSER)
  end

  test 'the accept header picks the format it prefers' do
    assert_equal :json, format_of(accept: 'application/json, text/plain, */*')
    assert_equal :text, format_of(accept: 'text/plain')
    assert_equal :json, format_of(accept: 'text/plain;q=0.5, application/json')
    assert_equal :html, format_of(accept: 'text/html', agent: 'curl/8.7.1')
  end

  test 'command line clients default to text' do
    [
      'curl/8.7.1', 'Wget/1.24.5', 'HTTPie/3.2.4', 'xh/0.24.0',
      'Mozilla/5.0 (Windows NT 10.0) PowerShell/7.4.6',
      'Mozilla/5.0 (Windows NT; Windows NT 10.0; en-US) WindowsPowerShell/5.1.19041.1'
    ].each do |agent|
      assert_equal :text, format_of(accept: '*/*', agent: agent), agent
      assert_equal :text, format_of(accept: nil, agent: agent), agent
    end
  end

  test 'command line clients can end the path with a format' do
    assert_equal :json, format_of('/mx/d53.co.json', agent: 'curl/8.7.1')
    assert_equal :html, format_of('/mx/d53.co.html', agent: 'curl/8.7.1')
  end

  test 'a malformed accept header is ignored' do
    assert_equal :html, format_of(accept: 'nonsense here')
    assert_equal :text, format_of(accept: 'nonsense here', agent: 'curl/8.7.1')
  end

  private

  def format_of(url = '/mx/d53.co', accept: '*/*', agent: nil)
    request = ActionDispatch::Request.new(
      Rack::MockRequest.env_for(
        url, { 'HTTP_ACCEPT' => accept, 'HTTP_USER_AGENT' => agent }.compact
      )
    )
    extension = request.path[/\.(json|html)\z/, 1]
    request.path_parameters = { format: extension }.compact
    LookupFormat.new(request).to_sym
  end
end
