===================================
How to Install the Workflow
===================================
There are two parts to the Nextflow workflow:

1. The Nextflow system that orchestrates the workflow
2. The actual running of the programs that are part of the workflow

These instructions will primarily describe how to install Nextflow on your computer so that you may start workflows using your computer. It does **not** assume that you will be running
the individual computational steps on your computer. "Your computer" may refer to your personal workstation or a server you may log in to.

Follow these steps to install Nextflow and its required components. These steps only need to be performed once.

If On Windows
=============
If you are on Windows, you may need to install two components: Windows Terminal and WSL2.

Install Windows Terminal
^^^^^^^^^^^^^^^^^^^^^^^^
To install Windows Terminal use Microsoft Store (https://apps.microsoft.com/store/apps). To learn more see: https://learn.microsoft.com/en-us/windows/terminal/install.

Install WSL2
^^^^^^^^^^^^^
Nextflow can only be run on a POSIX compatible operating system like Linux and MacOS. Users of Windows 10 and up may install WSL2 to natively run Linux apps in Windows. Follow these instructions from Microsoft to install WSL2 if it not installed: https://learn.microsoft.com/en-us/windows/wsl/install

Once installed you can easily access the command line of your new Ubuntu LTS installation by launching Windows Terminal and clicking the menu icon as depicted below. Note Ubuntu 20.04 may be a different version number on your system.

.. image:: /_static/windows-terminal-ubuntu.png

.. important::

    All steps must be performed on the command line. If you are on MacOS or Linux, open a terminal and run the given commands. If you are on Windows, open a command line as described above.

Install Nextflow
================
Follow the instructions at: https://www.nextflow.io/docs/latest/getstarted.html.

The workflow needs Nextflow 25.10 or newer. With an older version the run stops when it starts
and says which version is needed. ``nextflow -version`` shows the version you have, and
``nextflow self-update`` gets the newest.

Optional: Set up AWS CLI on local system
========================================
This step needs to be performed if AWS Batch or S3 are going to be used.

On **Ubuntu** (which you have if you follows the Windows directions above):

.. code::

    sudo apt update && sudo apt install -y awscli

If you are on **MacOS** or another Linux distribution, follow Amazon's directions here: https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html

Optional: Set up AWS credentials
================================
If you are going to run workflows on AWS Batch or use S3, set up your AWS credentials.

    1. Obtain the access key and secret key from the user’s AWS account. This can be found at https://us-east-1.console.aws.amazon.com/iamv2/home?region=us-east-1#/security_credentials?section=IAM_credentials. After logging in, click the “Create access key” button in the “Access keys” section, choose the “Command Line Interface” option, optionally give the access key a name, then create the key. Then copy and paste the access key and secret access key to a text editor for the next part.

    2. On the local system, run: ``aws configure``
	Enter the access key for “AWS Access Key ID”.
	Enter the secret key for “AWS Secret Access Key”.
	Hit <ENTER> for the other options.

Detailed instructions can be found at: https://docs.aws.amazon.com/cli/latest/userguide/cli-configure-files.html.

Optional: Set up PanoramaWeb credentials
==========================================
If you will be downloading files from Panorama for processing, you will need to set up your Panorama API key. Follow these instructions:

1. After logging into PanoramaWeb, click the user-shaped icon in the top-right next to your username and choose “External Tool Access”.
2. Click “Generate API Key” then “Copy To Clipboard”.
3. Then on the local system, run:
    ``nextflow secrets set PANORAMA_API_KEY "xxxxxxxxxxxxxxxxxxxxxxxx"``

    **Be sure to replace “xxxxxxxxxxxxxxxxxxxxxxxx” with your access key.**

Optional: Set up Slack notifications
====================================
The workflow can send you a Slack message when a run starts and when it ends, whether it succeeded or failed. This is off by default. To use it, create a Slack *incoming webhook* once, store its URL on the computer where you run Nextflow, and set ``slack.enabled = true`` in your configuration file (see :doc:`workflow_parameters`).

Messages are sent by a Slack app that you create in your own workspace, so they appear under the name and icon you give that app, with Slack's "APP" label. Each webhook delivers to one destination that you choose when you create it. If you choose yourself, the messages arrive as a private direct message and no one else sees your runs.

1. Go to https://api.slack.com/apps
2. Click "Create New App".
3. Click "Pick features", then "Continue".
4. Supply an app name (for example "Nextflow"). Under "Select a workspace", choose your Slack workspace (for example your organization or lab).
5. Type ``incoming-webhook``. Autocomplete should offer it before you finish typing. Click "Continue".
6. Leave the next page blank and click "Continue".
7. Leave the next page blank and click "Create and Install".

   In the window that opens, make sure the correct workspace is selected. Under "Channel for webhook", open the pull-down menu and choose either a channel to post in, or yourself if you want the messages sent directly to you as direct messages (recommended). Then click "Allow".

   The window should close, and the page should say that your app is ready.
8. Click "Go to App Settings", then click "Incoming Webhooks" under "Features". Copy the Webhook URL.
9. In your terminal, on the system where you run Nextflow, run:
    ``nextflow secrets set SLACK_WEBHOOK_URL '<your webhook URL>'``

    **Be sure to replace <your webhook URL> with the URL you copied.** It begins with ``https://hooks.slack.com/services/``.

You can now set ``slack.enabled = true`` in your pipeline configuration file.

.. note::
    Some Slack workspaces only let administrators install apps. If Slack asks you to request approval instead of installing the app, the webhook URL will not exist until an administrator approves the request.

.. warning::
    The webhook URL is a credential: anyone who has it can post to that destination. Store it only with ``nextflow secrets set``. Do not put it in your pipeline configuration file, which is uploaded as-is when results are uploaded to PanoramaWeb.

Optional: Install Docker on local system
=========================================
This step needs to be performed if processes (e.g., encyclopedia) are going to be run on your local computer. That is, the actual processing steps will be run locally.

Follow the Docker install guide at: https://docs.docker.com/engine/install/

Optional: Set up Docker credentials
===================================
If you are going to be running the steps of the workflow on the local system (e.g. running Encyclopedia on your computer), you will need access to execute Docker containers without having to use sudo. Instructions to set this up can be found at https://docs.docker.com/engine/install/linux-postinstall/, under the heading “Manage Docker as a non-root user”.


Optional: Use Apptainer or Singularity in place of Docker
==========================================================
The steps of the workflow run in containers, and by default Docker runs them. Where Docker is not available, as on most computer clusters, or not wanted, the workflow can use `Apptainer <https://apptainer.org/>`_ (or Singularity) instead. Install it following https://apptainer.org/docs/admin/main/installation.html, then add these lines to your pipeline configuration file, outside the ``params { }`` block:

.. code-block:: groovy

    docker.enabled = false

    apptainer {
        enabled    = true
        autoMounts = true
        cacheDir   = '/path/to/a/directory/for/container/images'
    }

Run the workflow as you otherwise would. Notes:

- ``docker.enabled = false`` is required. Without it the run stops at once with ``Cannot enable more than one container engine``.
- For Singularity, write ``singularity`` where the example says ``apptainer``.
- The first run downloads each container image the run needs and converts it for Apptainer, into ``cacheDir``. The largest, the one with ProteoWizard and Skyline, took about three minutes in a test and is 1.4 GB once converted (the Carafe GPU image is 3.5 GB); later runs reuse the converted images. Choose a ``cacheDir`` with room for them, and on a cluster one that every node can read.
- The results are the same as with Docker. The steps that run Windows programs (msconvert, BlibBuild and Skyline) are given the UTC time zone and a temporary directory of their own inside the task's work directory, as they have under Docker, so acquisition times do not depend on the time zone of the computer and nothing is left behind in ``/tmp``. If the work directory is on a slow shared file system, Nextflow's ``process.scratch`` setting moves each task, and that temporary directory with it, to a local disk.
- Carafe can use a GPU under Apptainer (``carafe.use_gpu``); see :doc:`workflow_parameters`.

.. note::
    This was tested with Apptainer 1.4.5 installed without setuid ("unprivileged" mode, the default of current Apptainer packages), where the whole workflow from msconvert to the Skyline document gave the same results as under Docker. It has not been tested with a setuid installation of Apptainer or with SingularityCE, where the Windows programs may not be able to start, and the QC report and Cascadia steps have not been run under Apptainer.
