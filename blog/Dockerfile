FROM python:3.13-slim

ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 BLOG_DATA_DIR=/app/data
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt \
    && mkdir -p /app/data \
    && chown 10001:10001 /app/data
COPY app.py .
COPY templates/ templates/
COPY static/ static/
USER 10001:10001
EXPOSE 8080
CMD ["python", "app.py", "serve", "--host", "0.0.0.0"]
