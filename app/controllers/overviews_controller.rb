class OverviewsController < ApplicationController
  def show
    @overview = Overview.includes(:queries).find(params[:id])
    @search = Search.new(@overview.slice(:domain, :type, :server))
  end

  def destroy
    Overview.for_session(session.id.to_s).find(params[:id]).destroy!

    redirect_to root_path
  end
end
