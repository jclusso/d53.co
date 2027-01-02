class ComparisonsController < ApplicationController
  def show
    @comparison = Comparison.includes(:queries).find(params[:id])
    @search = Search.after(SessionHistory.recent(session.id.to_s, limit: 25))
    @search.assign_attributes(@comparison.slice(:domain, :type))
  end

  def destroy
    Comparison.for_session(session.id.to_s).find(params[:id]).destroy!

    redirect_to root_path
  end
end
