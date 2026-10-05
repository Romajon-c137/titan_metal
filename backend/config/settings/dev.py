from .base import *  # noqa: F401,F403
from .base import env

env.read_env(overwrite=False)  # подхватываем .env, если есть

DEBUG = True
ALLOWED_HOSTS = ["*"]
CSRF_TRUSTED_ORIGINS = ["http://localhost:8000", "http://127.0.0.1:8000"]
