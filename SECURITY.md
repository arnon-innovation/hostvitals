# Security

## Report a problem

Please do not open a public issue. Use **Security > Report a vulnerability** in this repository, which only the maintainers can see. Say what an attacker could do and how to repeat it.

## Supported versions

Until 1.0, only the newest version gets fixes.

## What to expect of the agent

It reads values and cannot change the server. It has no default token, accepts only local connections until you set a certificate, and sends nothing on its own. Anything that breaks one of these is a security problem.
