require 'test_helper'

# Chrome 158 rejects the "*" origin Capybara 3.40.0 passes to
# Storage.clearDataForOrigin when resetting a session
# (teamcapybara/capybara#2865). Remove once a Capybara release fixes it.
if Gem.loaded_specs['capybara'].version == Gem::Version.new('3.40.0')
  Capybara::Selenium::Driver::ChromeDriver.prepend(Module.new do
    private

    def execute_cdp(cmd, params = {})
      return super unless cmd == 'Storage.clearDataForOrigin' && params[:origin] == '*'

      super('Network.clearBrowserCookies')
    end
  end)
end

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [1400, 1400]
end
