import { randomUUID } from 'node:crypto';
import express, {
  type Express,
  type NextFunction,
  type Request,
  type Response,
} from 'express';
import { loadConfig, type AppConfig } from './config';
import { createLogger, type AppLogger } from './logger';
import { createMetrics, type AppMetrics } from './metrics';

export interface CreateAppOptions {
  config?: AppConfig;
  logger?: AppLogger;
  metrics?: AppMetrics;
}

export interface AppInstance {
  app: Express;
  metrics: AppMetrics;
  isShuttingDown: () => boolean;
  setShuttingDown: (value: boolean) => void;
}

interface HttpErrorLike {
  status?: number;
  statusCode?: number;
  message?: string;
}

function resolveRequestId(req: Request): string {
  const headerValue = req.header('x-request-id');
  if (typeof headerValue === 'string') {
    const trimmed = headerValue.trim();
    if (trimmed.length > 0 && trimmed.length <= 128) {
      return trimmed;
    }
  }
  return randomUUID();
}

function getNormalizedRoute(req: Request, res: Response): string {
  const routePath = (req.route as { path?: unknown } | undefined)?.path;
  if (typeof routePath === 'string') {
    return `${req.baseUrl}${routePath}`;
  }
  if (typeof res.locals.routeLabel === 'string') {
    return res.locals.routeLabel;
  }
  return 'unmatched';
}

function getStatusCode(err: unknown): number {
  if (typeof err === 'object' && err !== null) {
    const candidate = err as HttpErrorLike;
    const rawStatus = candidate.statusCode ?? candidate.status;
    if (typeof rawStatus === 'number' && rawStatus >= 400 && rawStatus < 600) {
      return rawStatus;
    }
  }
  return 500;
}

export function createApp(options: CreateAppOptions = {}): AppInstance {
  const config = options.config ?? loadConfig();
  const logger = options.logger ?? createLogger(config);
  const metrics = options.metrics ?? createMetrics();

  let shuttingDown = false;

  const app = express();
  app.disable('x-powered-by');
  app.use(express.json({ limit: '100kb' }));

  app.use((req: Request, res: Response, next: NextFunction) => {
    const startNs = process.hrtime.bigint();
    const requestId = resolveRequestId(req);
    res.locals.requestId = requestId;
    res.setHeader('x-request-id', requestId);

    res.on('finish', () => {
      const durationSeconds = Number(process.hrtime.bigint() - startNs) / 1e9;
      const route = getNormalizedRoute(req, res);
      const statusCode = String(res.statusCode);
      const labels = {
        method: req.method,
        route,
        status_code: statusCode,
      };

      metrics.httpRequestsTotal.inc(labels);
      metrics.httpRequestDurationSeconds.observe(labels, durationSeconds);

      if (res.statusCode >= 400) {
        metrics.httpErrorsTotal.inc(labels);
      }

      const logPayload = {
        requestId,
        method: req.method,
        path: req.originalUrl,
        route,
        statusCode: res.statusCode,
        durationMs: Number((durationSeconds * 1000).toFixed(3)),
      };

      if (route === '/metrics') {
        logger.debug(logPayload, 'HTTP request completed');
      } else if (res.statusCode >= 500) {
        logger.error(logPayload, 'HTTP request failed');
      } else if (res.statusCode >= 400) {
        logger.warn(logPayload, 'HTTP request completed with client error');
      } else {
        logger.info(logPayload, 'HTTP request completed');
      }
    });

    next();
  });

  app.get('/', (_req: Request, res: Response) => {
    res.status(200).json({
      message: 'Hello from DevOps Task!',
      status: 'running',
      version: config.appVersion,
    });
  });

  app.get('/health', (_req: Request, res: Response) => {
    const uptime = Number(process.uptime().toFixed(3));
    if (shuttingDown) {
      res.status(503).json({
        status: 'shutting_down',
        uptime,
        version: config.appVersion,
        env: config.appEnv,
      });
      return;
    }

    res.status(200).json({
      status: 'healthy',
      uptime,
      version: config.appVersion,
      env: config.appEnv,
    });
  });

  app.get('/metrics', async (_req: Request, res: Response, next: NextFunction) => {
    try {
      const payload = await metrics.register.metrics();
      res.setHeader('Content-Type', metrics.register.contentType);
      res.status(200).send(payload);
    } catch (err: unknown) {
      next(err);
    }
  });

  app.use((req: Request, res: Response) => {
    res.locals.routeLabel = 'unmatched';
    const requestId =
      typeof res.locals.requestId === 'string' ? res.locals.requestId : resolveRequestId(req);

    res.status(404).json({
      error: 'Not Found',
      message: 'The requested resource was not found',
      statusCode: 404,
      requestId,
    });
  });

  app.use((err: unknown, req: Request, res: Response, _next: NextFunction) => {
    const statusCode = getStatusCode(err);
    const requestId =
      typeof res.locals.requestId === 'string' ? res.locals.requestId : resolveRequestId(req);

    logger.error(
      {
        err,
        requestId,
        method: req.method,
        path: req.originalUrl,
        statusCode,
      },
      'Unhandled application error',
    );

    if (res.headersSent) {
      return;
    }

    const isProduction = config.appEnv === 'production';
    const message =
      statusCode >= 500
        ? isProduction || !(err instanceof Error)
          ? 'An unexpected error occurred'
          : err.message
        : err instanceof Error
          ? err.message
          : 'Bad Request';

    res.status(statusCode).json({
      error: statusCode >= 500 ? 'Internal Server Error' : 'Bad Request',
      message,
      statusCode,
      requestId,
    });
  });

  return {
    app,
    metrics,
    isShuttingDown: () => shuttingDown,
    setShuttingDown: (value: boolean) => {
      shuttingDown = value;
    },
  };
}
