require 'test_helper'

class PublicAddressTest < ActiveSupport::TestCase
  test 'allows ordinary public addresses' do
    addresses = %w[
      1.1.1.1 8.8.8.8 198.41.0.4 9.255.255.255 11.0.0.0 100.63.255.255
      100.128.0.0 172.15.255.255 172.32.0.0 192.167.255.255 192.169.0.0
      198.17.255.255 198.20.0.0 223.255.255.255 2001:503:ba3e::2:30
      2001:200::1 2606:4700:4700::1111 2801:1b8:10::b 2A00:1450::1
    ]
    assert_empty(addresses.reject { |address| PublicAddress.allowed?(address) })
  end

  test 'refuses addresses that are not public' do
    {
      'this network' => %w[0.0.0.0 0.1.2.3],
      'private' => %w[
        10.0.0.0 10.255.255.255 172.16.0.1 172.31.255.255 192.168.0.1
      ],
      'shared (CGNAT)' => %w[100.64.0.0 100.127.255.255],
      'loopback' => %w[127.0.0.1 127.255.255.255 ::1],
      'link-local' => %w[169.254.169.254 fe80::1 febf::1 fec0::1],
      'protocol assignments' => %w[192.0.0.1 192.0.0.170],
      'documentation' => %w[
        192.0.2.1 198.51.100.1 203.0.113.1 2001:db8::1 3fff::1
      ],
      'benchmarking' => %w[198.18.0.1 198.19.255.255 2001:2::1],
      '6to4' => %w[192.88.99.1 2002:0a00:0001::1 2002:7f00:1::],
      'multicast' => %w[224.0.0.1 239.255.255.255 ff02::1 ff0e::1],
      'reserved' => %w[240.0.0.1 255.255.255.255 4000::1 5f00::1 100::1],
      'unspecified' => %w[::],
      'unique local' => %w[fc00::1 fdaa::3 fdaa:0:1::2 fdff::1],
      'IPv4 inside IPv6' => %w[
        ::ffff:10.0.0.1 ::ffff:7f00:1 ::FFFF:A00:1 ::ffff:8.8.8.8 ::10.0.0.1
        ::ffff:0:10.0.0.1
      ],
      'NAT64' => %w[64:ff9b::10.0.0.1 64:ff9b::808:808 64:ff9b:1::1],
      'Teredo' => %w[2001:0:4136:e378:8000:63bf:3fff:fdd2]
    }.each do |kind, addresses|
      addresses.each do |address|
        refute PublicAddress.allowed?(address), "#{kind}: #{address}"
      end
    end
  end

  test 'refuses anything that is not one plain address' do
    [
      nil, '', 'localhost', 'example.com', '1.1.1.0/24', '::/0', '0x7f.1',
      '2130706433', '0177.0.0.1', '127.1', '[2606:4700::1]', '1.1.1.1:53',
      '2606:4700::1%eth0', "1.1.1.1\n127.0.0.1", "1.1.1.1\n"
    ].each { |value| refute PublicAddress.allowed?(value), value.inspect }
  end
end
