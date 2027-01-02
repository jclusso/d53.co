class ApplicationController < ActionController::Base
  default_form_builder ApplicationFormBuilder

  private

  # A new session has no id until something is stored in it.
  def ensure_session_id
    session[:started] = true if session.id.blank?
    session.id.to_s
  end

  def not_found
    raise ActionController::RoutingError.new('Not Found')
  end
end
