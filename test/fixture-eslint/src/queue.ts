// Existing code with lint errors the project hasn't fixed yet.
export function handle(job: any): any {
  return job;
}

export const retry = (job: any) => handle(job);
