# Turns an authoritative lookup away while another one is running.
module RunsTraces
  extend ActiveSupport::Concern

  included do
    rescue_from DNSTrace::Busy, with: :trace_busy
  end

  private

  def trace_busy
    response.headers['Retry-After'] = DNSTrace::Client::TOTAL_TIME.to_s
    response.headers['Cache-Control'] = 'no-store'
    render_trace_busy
  end

  def render_trace_busy
    render :trace_busy, formats: :html, status: :service_unavailable
  end
end
