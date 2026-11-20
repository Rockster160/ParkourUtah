class LogTrackersController < ApplicationController
  before_action :validate_admin

  def index
    @loggers = LogTracker.order(id: :desc).page(params[:page]).without_count
  end

  def show
    @logger = LogTracker.find(params[:id])
  end

end
