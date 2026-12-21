# frozen_string_literal: true

class PostsController < ApplicationController
  def index
    @posts = Post.order(:id)
  end

  def create
    Post.create!(title: params.require(:title))
    redirect_to posts_path
  end
end
