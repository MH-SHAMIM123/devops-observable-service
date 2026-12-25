import { Writable } from 'node:stream';
import pino from 'pino';
import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { createApp } from '../src/app';
import type { AppConfig } from '../src/config';
import { createLogger } from '../src/logger';

function createSilentTestLogger() {
  const lines: string[] = [];
  const stream = new Writable({
    write(chunk: Buffer, _encoding, callback) {
      lines.push(chunk.toString('utf8'));
      callback();
    },
  });

  const logger = pino(
    {
      level: 'debug',
      base: {
        service: 'devops-observable-service',
        env: 'test',
        version: '9.9.9',
      },
      timestamp: pino.stdTimeFunctions.isoTime,
      formatters: {
        level: (label: string) => ({ level: label }),
      },
    },
    stream,
  );

  return { logger, lines };
}

const baseConfig: AppConfig = {
  port: 8080,
  logLevel: 'silent',
  appEnv: 'test',
  appVersion: '1.2.3-test',
};

describe('observable web service', () => {
  it('GET / returns expected response shape and configured version', async () => {
    const { logger } = createSilentTestLogger();
    const { app } = createApp({ config: baseConfig, logger });

    const res = await request(app).get('/');

    expect(res.status).toBe(200);
    expect(res.headers['x-powered-by']).toBeUndefined();
    expect(res.headers['x-request-id']).toBeTruthy();
    expect(res.body).toEqual({
      message: 'Hello from DevOps Task!',
      status: 'running',
      version: '1.2.3-test',
    });
  });

  it('preserves incoming x-request-id header when provided', async () => {
    const { logger } = createSilentTestLogger();
    const { app } = createApp({ config: baseConfig, logger });

    const res = await request(app).get('/').set('x-request-id', 'req-12345');

    expect(res.status).toBe(200);
    expect(res.headers['x-request-id']).toBe('req-12345');
  });

  it('GET /health returns 200 normally and 503 when shutting down', async () => {
    const { logger } = createSilentTestLogger();
    const { app, setShuttingDown } = createApp({ config: baseConfig, logger });

    const healthyRes = await request(app).get('/health');
    expect(healthyRes.status).toBe(200);
    expect(healthyRes.body).toMatchObject({
      status: 'healthy',
      version: '1.2.3-test',
      env: 'test',
    });
    expect(typeof healthyRes.body.uptime).toBe('number');

    setShuttingDown(true);

    const shuttingDownRes = await request(app).get('/health');
    expect(shuttingDownRes.status).toBe(503);
    expect(shuttingDownRes.body).toMatchObject({
      status: 'shutting_down',
      version: '1.2.3-test',
      env: 'test',
    });
  });

  it('GET /metrics exposes Prometheus text format with custom HTTP metrics', async () => {
    const { logger } = createSilentTestLogger();
    const { app } = createApp({ config: baseConfig, logger });

    await request(app).get('/');
    await request(app).get('/does-not-exist');

    const metricsRes = await request(app).get('/metrics');

    expect(metricsRes.status).toBe(200);
    expect(metricsRes.headers['content-type']).toContain('text/plain');
    expect(metricsRes.text).toContain('http_requests_total');
    expect(metricsRes.text).toContain('http_errors_total');
    expect(metricsRes.text).toContain('http_request_duration_seconds');
  });

  it('returns 404 JSON for unknown routes and increments http_errors_total with route="unmatched"', async () => {
    const { logger } = createSilentTestLogger();
    const { app } = createApp({ config: baseConfig, logger });

    const notFoundRes = await request(app).get('/unknown/high-cardinality/path/123');
    expect(notFoundRes.status).toBe(404);
    expect(notFoundRes.body).toMatchObject({
      error: 'Not Found',
      statusCode: 404,
    });
    expect(typeof notFoundRes.body.requestId).toBe('string');

    const metricsRes = await request(app).get('/metrics');
    expect(metricsRes.status).toBe(200);
    expect(metricsRes.text).toContain(
      'http_errors_total{method="GET",route="unmatched",status_code="404"} 1',
    );
    expect(metricsRes.text).toContain(
      'http_requests_total{method="GET",route="unmatched",status_code="404"} 1',
    );
  });

  it('handles malformed JSON payloads cleanly without leaking stack traces in production', async () => {
    const { logger } = createSilentTestLogger();
    const prodConfig: AppConfig = {
      ...baseConfig,
      appEnv: 'production',
    };
    const { app } = createApp({ config: prodConfig, logger });

    const res = await request(app)
      .post('/')
      .set('Content-Type', 'application/json')
      .send('{"invalidJson":');

    expect(res.status).toBe(400);
    expect(res.body).toMatchObject({
      error: 'Bad Request',
      statusCode: 400,
    });
    expect(res.body.stack).toBeUndefined();
  });

  it('returns 500 JSON without leaking error details in production', async () => {
    const { logger } = createSilentTestLogger();
    const prodConfig: AppConfig = {
      ...baseConfig,
      appEnv: 'production',
    };
    const { app, metrics } = createApp({ config: prodConfig, logger });
    const originalMetrics = metrics.register.metrics.bind(metrics.register);
    metrics.register.metrics = async () => {
      throw new Error('sensitive internal failure');
    };

    const res = await request(app).get('/metrics');

    expect(res.status).toBe(500);
    expect(res.body).toMatchObject({
      error: 'Internal Server Error',
      message: 'An unexpected error occurred',
      statusCode: 500,
    });
    expect(JSON.stringify(res.body)).not.toContain('sensitive internal failure');
    metrics.register.metrics = originalMetrics;
  });

  it('creates a structured pino logger with string level labels and metadata', () => {
    const { logger, lines } = createSilentTestLogger();
    logger.info('structured log check');
    expect(lines.length).toBe(1);
    const parsed = JSON.parse(lines[0]) as Record<string, unknown>;
    expect(parsed).toMatchObject({
      level: 'info',
      service: 'devops-observable-service',
      env: 'test',
      version: '9.9.9',
      msg: 'structured log check',
    });
    expect(typeof parsed.time).toBe('string');

    const defaultLogger = createLogger(baseConfig);
    expect(defaultLogger.level).toBe('silent');
  });
});
