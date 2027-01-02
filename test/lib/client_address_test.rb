require 'test_helper'

class ClientAddressTest < ActiveSupport::TestCase
  CLOUDFLARE_IP = '172.68.1.1'
  FLY_APP_IP = '66.241.125.28'

  test 'uses the visitor Cloudflare forwards' do
    assert_equal '203.0.113.1', address(
      'Fly-Client-IP' => CLOUDFLARE_IP, 'CF-Connecting-IP' => '203.0.113.1'
    )
    assert_equal '203.0.113.1', address(
      'Fly-Client-IP' => '2606:4700::1', 'CF-Connecting-IP' => '203.0.113.1'
    )
  end

  test 'ignores a Cloudflare header from anyone else' do
    assert_equal '198.51.100.1', address(
      'Fly-Client-IP' => '198.51.100.1', 'CF-Connecting-IP' => '203.0.113.1'
    )
  end

  test 'uses the connecting address when Cloudflare names no visitor' do
    assert_equal CLOUDFLARE_IP, address('Fly-Client-IP' => CLOUDFLARE_IP)
  end

  test 'uses the remote ip away from Fly' do
    assert_equal FLY_APP_IP, address({})
  end

  test 'groups IPv6 addresses by network' do
    assert_equal '2001:db8:1:2::', address(
      'Fly-Client-IP' => CLOUDFLARE_IP, 'CF-Connecting-IP' => '2001:db8:1:2:3:4:5:6'
    )
  end

  private

  def address(headers)
    request = ActionDispatch::TestRequest.create(
      'HTTP_X_FORWARDED_FOR' => "203.0.113.9, #{FLY_APP_IP}"
    )
    request.headers.merge!(headers)
    request.remote_ip = FLY_APP_IP
    ClientAddress.new(request).to_s
  end
end
